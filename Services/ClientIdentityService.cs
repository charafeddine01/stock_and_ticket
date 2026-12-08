using System;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using StockPortal.Data;

namespace StockPortal.Services
{
    /// <summary>
    /// Holds the normalized OS username of the current host PC captured at application startup.
    /// Used for local-PC requests; remote LAN clients resolve their own per-request/session identity.
    /// </summary>
    public static class AppClientIdentity
    {
        public static string CurrentPcUsername { get; private set; } = NormalizeUsername(Environment.UserName);

        public static void InitializeFromEnvironment()
        {
            CurrentPcUsername = NormalizeUsername(Environment.UserName);
        }

        public static string NormalizeUsername(string? rawUsername)
        {
            if (string.IsNullOrWhiteSpace(rawUsername))
            {
                return string.Empty;
            }

            string clean = rawUsername.Trim();
            if (clean.Contains('\\'))
            {
                clean = clean.Split('\\').Last();
            }
            if (clean.Contains('@'))
            {
                clean = clean.Split('@').First();
            }

            clean = clean.Trim();
            if (clean.Equals("Unspecified", StringComparison.OrdinalIgnoreCase) ||
                clean.Equals("Unknown", StringComparison.OrdinalIgnoreCase))
            {
                return string.Empty;
            }

            return clean;
        }
    }

    public interface IClientIdentityService
    {
        string GetClientUsername(HttpContext? contextOverride = null);
        Task<string> ResolveClientUsernameAsync(HttpContext? context, StockDbContext? dbContext, IConfiguration? configuration, string? explicitUsername = null);
        void SetClientUsername(HttpContext? context, string? username);
        void ClearClientUsername(HttpContext? context);
    }

    /// <summary>
    /// Centralized client username resolver and store. Resolves the client PC's username once,
    /// saves it in request/session scope, and exposes it consistently across the application.
    /// </summary>
    public class ClientIdentityService : IClientIdentityService
    {
        public const string HttpContextItemKey = "ResolvedClientUsername";
        public const string SessionKey = "ClientUsername";

        private readonly IHttpContextAccessor _httpContextAccessor;

        public ClientIdentityService(IHttpContextAccessor httpContextAccessor)
        {
            _httpContextAccessor = httpContextAccessor;
        }

        public string GetClientUsername(HttpContext? contextOverride = null)
        {
            var context = contextOverride ?? _httpContextAccessor.HttpContext;
            if (context == null)
            {
                return AppClientIdentity.CurrentPcUsername;
            }

            if (context.Items.TryGetValue(HttpContextItemKey, out var itemVal) && itemVal is string stored && !string.IsNullOrWhiteSpace(stored))
            {
                return stored;
            }

            var domainClaim = context.User?.FindFirst("DomainUser")?.Value;
            var normalizedClaim = AppClientIdentity.NormalizeUsername(domainClaim);
            if (!string.IsNullOrWhiteSpace(normalizedClaim))
            {
                return normalizedClaim;
            }

            if (HasSession(context))
            {
                var sessionUser = AppClientIdentity.NormalizeUsername(context.Session.GetString(SessionKey));
                if (!string.IsNullOrWhiteSpace(sessionUser))
                {
                    return sessionUser;
                }
            }

            if (NetworkInfoHelper.IsLocalRequest(context))
            {
                return AppClientIdentity.CurrentPcUsername;
            }

            return string.Empty;
        }

        public async Task<string> ResolveClientUsernameAsync(
            HttpContext? context,
            StockDbContext? dbContext,
            IConfiguration? configuration,
            string? explicitUsername = null)
        {
            if (context == null)
            {
                return AppClientIdentity.CurrentPcUsername;
            }

            var explicitClean = AppClientIdentity.NormalizeUsername(explicitUsername);
            if (!string.IsNullOrWhiteSpace(explicitClean))
            {
                SetClientUsername(context, explicitClean);
                return explicitClean;
            }

            if (context.Items.TryGetValue(HttpContextItemKey, out var cached) && cached is string cachedUser && !string.IsNullOrWhiteSpace(cachedUser))
            {
                return cachedUser;
            }

            string? rawUser = null;

            // 1. Server-verified authenticated identity (IIS / Kestrel Negotiate / Kerberos or active Cookie DomainUser)
            if (context.User?.Identity?.IsAuthenticated == true)
            {
                rawUser = context.User.FindFirst("DomainUser")?.Value ?? context.User.Identity.Name;
            }

            // 2. Trusted reverse-proxy headers (honored ONLY if Authentication:TrustProxyHeaders is true)
            bool trustProxyHeaders = SafeGetBool(configuration, "Authentication:TrustProxyHeaders", false);
            if (string.IsNullOrWhiteSpace(rawUser) && trustProxyHeaders)
            {
                rawUser = context.Request.Headers["LOGON_USER"].FirstOrDefault()
                    ?? context.Request.Headers["REMOTE_USER"].FirstOrDefault()
                    ?? context.Request.Headers["X-Remote-User"].FirstOrDefault();
            }

            // 3. Non-interactive NTLM Type 3 Authorization header (if transmitted by client)
            if (string.IsNullOrWhiteSpace(rawUser))
            {
                var authHeader = context.Request.Headers["Authorization"].FirstOrDefault();
                if (!string.IsNullOrWhiteSpace(authHeader) && authHeader.StartsWith("NTLM ", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        var tokenBytes = Convert.FromBase64String(authHeader.Substring(5).Trim());
                        var parsed = NtlmAuthHelper.ParseType3(tokenBytes);
                        if (!string.IsNullOrWhiteSpace(parsed.username))
                        {
                            rawUser = parsed.username;
                        }
                    }
                    catch { }
                }
            }

            // 4. Localhost / same-machine request: use the global current PC username
            if (string.IsNullOrWhiteSpace(rawUser) && NetworkInfoHelper.IsLocalRequest(context))
            {
                rawUser = AppClientIdentity.CurrentPcUsername;
            }

            // 5. Remote LAN client heuristics (NetBIOS type 0x03 -> Asset DB mapping -> explicit config mapping)
            if (string.IsNullOrWhiteSpace(rawUser))
            {
                var clientIp = NetworkInfoHelper.GetClientIpAddress(context);

                try
                {
                    rawUser = NetworkInfoHelper.ResolveNetBiosUser(clientIp, 400);
                }
                catch { }

                if (string.IsNullOrWhiteSpace(rawUser) && dbContext != null)
                {
                    try
                    {
                        string clientDevice = NetworkInfoHelper.GetClientDeviceName(context);
                        if (!string.IsNullOrWhiteSpace(clientDevice) && !clientDevice.StartsWith("Unknown", StringComparison.OrdinalIgnoreCase))
                        {
                            var matchedAsset = await dbContext.Assets
                                .Include(a => a.User)
                                .FirstOrDefaultAsync(a =>
                                    a.HospitalNo != null &&
                                    a.HospitalNo.ToLower() == clientDevice.ToLower() &&
                                    a.User != null &&
                                    a.User.IsActive == true);

                            if (matchedAsset?.User != null)
                            {
                                rawUser = matchedAsset.User.DomainUser ?? matchedAsset.User.FullName;
                            }
                        }
                    }
                    catch { }
                }

                if (string.IsNullOrWhiteSpace(rawUser))
                {
                    rawUser = NetworkInfoHelper.ResolveWorkstationUser(context, configuration);
                }
            }

            string cleanUsername = AppClientIdentity.NormalizeUsername(rawUser);
            if (!string.IsNullOrWhiteSpace(cleanUsername))
            {
                SetClientUsername(context, cleanUsername);
            }

            return cleanUsername;
        }

        public void SetClientUsername(HttpContext? context, string? username)
        {
            if (context == null) return;

            var clean = AppClientIdentity.NormalizeUsername(username);
            if (string.IsNullOrWhiteSpace(clean))
            {
                ClearClientUsername(context);
                return;
            }

            context.Items[HttpContextItemKey] = clean;
            if (HasSession(context))
            {
                context.Session.SetString(SessionKey, clean);
            }
        }

        public void ClearClientUsername(HttpContext? context)
        {
            if (context == null) return;

            context.Items.Remove(HttpContextItemKey);
            if (HasSession(context))
            {
                context.Session.Remove(SessionKey);
            }
        }

        private static bool HasSession(HttpContext context)
        {
            return context.Features.Get<Microsoft.AspNetCore.Http.Features.ISessionFeature>()?.Session != null;
        }

        private static bool SafeGetBool(IConfiguration? config, string key, bool defaultValue = false)
        {
            if (config == null) return defaultValue;
            try
            {
                var section = config.GetSection(key);
                if (section == null || string.IsNullOrWhiteSpace(section.Value)) return defaultValue;
                return bool.TryParse(section.Value, out bool val) ? val : defaultValue;
            }
            catch
            {
                return defaultValue;
            }
        }
    }
}
