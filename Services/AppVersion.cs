using System.Reflection;
using System.Text.Json;

namespace StockPortal
{
    public static class AppVersion
    {
        private static string? _version;
        private static string? _deployDate;
        private static readonly object _lock = new();
        private static bool _initialized;

        public static string Current
        {
            get
            {
                EnsureInitialized();
                return _version ?? "1.0.0";
            }
        }

        public static string? DeployDate
        {
            get
            {
                EnsureInitialized();
                return _deployDate;
            }
        }

        private static void EnsureInitialized()
        {
            if (_initialized) return;

            lock (_lock)
            {
                if (_initialized) return;

                try
                {
                    // 1. Check version.json in BaseDirectory or CurrentDirectory
                    var candidatePaths = new[]
                    {
                        Path.Combine(AppContext.BaseDirectory, "version.json"),
                        Path.Combine(Directory.GetCurrentDirectory(), "version.json")
                    };

                    foreach (var path in candidatePaths)
                    {
                        if (File.Exists(path))
                        {
                            try
                            {
                                var json = File.ReadAllText(path);
                                using var doc = JsonDocument.Parse(json);
                                var root = doc.RootElement;
                                
                                if (root.TryGetProperty("version", out var vProp) ||
                                    root.TryGetProperty("Version", out vProp))
                                {
                                    var val = vProp.GetString();
                                    if (!string.IsNullOrWhiteSpace(val))
                                    {
                                        _version = val.Trim();
                                    }
                                }

                                if (root.TryGetProperty("deployedAt", out var dProp) ||
                                    root.TryGetProperty("DeployedAt", out dProp) ||
                                    root.TryGetProperty("DeployDate", out dProp))
                                {
                                    _deployDate = dProp.GetString();
                                }

                                if (!string.IsNullOrWhiteSpace(_version))
                                {
                                    break;
                                }
                            }
                            catch
                            {
                                // Continue to next candidate or fallback
                            }
                        }
                    }

                    // 2. Fallback to Assembly attributes
                    if (string.IsNullOrWhiteSpace(_version))
                    {
                        var assembly = typeof(AppVersion).Assembly;
                        var infoVersion = assembly
                            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?
                            .InformationalVersion;

                        if (!string.IsNullOrWhiteSpace(infoVersion))
                        {
                            _version = infoVersion.Split('+')[0].Trim();
                        }
                        else
                        {
                            var v = assembly.GetName().Version;
                            if (v != null)
                            {
                                _version = $"{v.Major}.{v.Minor}.{(v.Build >= 0 ? v.Build : 0)}";
                            }
                        }
                    }
                }
                catch
                {
                    // Fallback cleanly
                }

                if (string.IsNullOrWhiteSpace(_version))
                {
                    _version = "1.0.0";
                }

                _initialized = true;
            }
        }
    }
}
