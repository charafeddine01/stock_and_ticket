using System.Globalization;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Localization;
using Microsoft.EntityFrameworkCore;
using StockPortal.Data;
using StockPortal.Middleware;
using StockPortal.Models;
using StockPortal.Services;

var builder = WebApplication.CreateBuilder(args);

// Capture host PC username once into global client identity state (used only for local requests)
AppClientIdentity.InitializeFromEnvironment();

// Data Protection Keys Persistence (persisted to ./keys for consistent authentication & anti-forgery across reboots on Linux)
var keysFolder = Path.Combine(builder.Environment.ContentRootPath, "keys");
if (!Directory.Exists(keysFolder))
{
    try { Directory.CreateDirectory(keysFolder); } catch { }
}
builder.Services.AddDataProtection()
    .PersistKeysToFileSystem(new DirectoryInfo(keysFolder))
    .SetApplicationName("SOLVIS");

// Add services to the container.
builder.Services.AddControllersWithViews();
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<IClientIdentityService, ClientIdentityService>();
builder.Services.AddScoped<ICurrentUserService, CurrentUserService>();
builder.Services.AddScoped<INotificationService, NotificationService>();
builder.Services.AddScoped<ILocalizationService, LocalizationService>();
builder.Services.AddScoped<IPasswordHasher<User>, PasswordHasher<User>>();

// Session support (for testing identity switching)
builder.Services.AddDistributedMemoryCache();
builder.Services.AddSession(options =>
{
    options.IdleTimeout = TimeSpan.FromHours(8);
    options.Cookie.HttpOnly = true;
    options.Cookie.IsEssential = true;
});

// Localization configuration
builder.Services.AddLocalization();
var supportedCultures = new[]
{
    new CultureInfo("en"),
    new CultureInfo("ar")
};

builder.Services.Configure<RequestLocalizationOptions>(options =>
{
    options.DefaultRequestCulture = new RequestCulture("en");
    options.SupportedCultures = supportedCultures;
    options.SupportedUICultures = supportedCultures;
    options.RequestCultureProviders = new List<IRequestCultureProvider>
    {
        new QueryStringRequestCultureProvider(),
        new CookieRequestCultureProvider(),
        new AcceptLanguageHeaderRequestCultureProvider()
    };
});

// Authentication
builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
    .AddCookie(options =>
    {
        options.Cookie.Name = "SOLVIS.DomainAuth";
        options.Cookie.HttpOnly = true;
        options.Cookie.SameSite = SameSiteMode.Lax;
        options.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
        options.ExpireTimeSpan = TimeSpan.FromDays(30);
        options.LoginPath = "/Account/Login";
        options.LogoutPath = "/Account/Logout";
        options.AccessDeniedPath = "/Account/AccessDenied";
    });

// Multi-provider Database setup (MySQL or SQLite)
var dbProvider = builder.Configuration.GetValue<string>("DatabaseProvider") ?? "MySql";
var mySqlConn = builder.Configuration.GetConnectionString("MySqlConnection") 
                ?? builder.Configuration.GetConnectionString("DefaultConnection") 
                ?? "server=localhost;port=3306;database=SOLVIS_DB;user=solvis_user;password=solvis;CharSet=utf8mb4;";
var sqliteConn = builder.Configuration.GetConnectionString("SqliteConnection") 
                 ?? $"Data Source={Path.Combine(builder.Environment.ContentRootPath, "solvis.db")}";

bool isExplicitMySql = dbProvider.Equals("MySql", StringComparison.OrdinalIgnoreCase);
bool isExplicitSqlite = dbProvider.Equals("Sqlite", StringComparison.OrdinalIgnoreCase);

bool useMySql = false;
if (isExplicitMySql)
{
    // SQLite disabled: Exclusively connect to MySQL
    useMySql = true;
}
else if (isExplicitSqlite)
{
    useMySql = false;
}
else // "Auto" mode: probe MySQL first, fallback to SQLite if absent
{
    try
    {
        using var testConn = new MySqlConnector.MySqlConnection(mySqlConn);
        var connectTask = testConn.OpenAsync();
        if (connectTask.Wait(1500) && testConn.State == System.Data.ConnectionState.Open)
        {
            useMySql = true;
            testConn.Close();
        }
    }
    catch
    {
        useMySql = false;
    }
}

if (useMySql)
{
    builder.Services.AddDbContext<StockDbContext>(options =>
        options.UseMySql(mySqlConn, new MySqlServerVersion(new Version(8, 0, 36)), mySqlOptions =>
        {
            mySqlOptions.EnableRetryOnFailure(maxRetryCount: 3, maxRetryDelay: TimeSpan.FromSeconds(2), errorNumbersToAdd: null);
        })
    );
}
else
{
    // Resilient fallback to SQLite (solvis.db) - ensures 100% portal uptime even if MySQL is absent or stopped
    builder.Services.AddDbContext<StockDbContext>(options =>
        options.UseSqlite(sqliteConn)
    );
}

var app = builder.Build();

// Seed database on startup
using (var scope = app.Services.CreateScope())
{
    var services = scope.ServiceProvider;
    try
    {
        var context = services.GetRequiredService<StockDbContext>();
        DbInitializer.Initialize(context);
    }
    catch (Exception ex)
    {
        var logger = services.GetRequiredService<ILogger<Program>>();
        logger.LogError(ex, "An error occurred while seeding the database.");
    }
}

// Configure HTTP pipeline
app.UseForwardedHeaders(new ForwardedHeadersOptions
{
    ForwardedHeaders = Microsoft.AspNetCore.HttpOverrides.ForwardedHeaders.XForwardedFor | Microsoft.AspNetCore.HttpOverrides.ForwardedHeaders.XForwardedProto,
    KnownProxies = { System.Net.IPAddress.Parse("127.0.0.1"), System.Net.IPAddress.Parse("::1") }
});

if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}

app.UseHttpsRedirection();

// Security Response Headers (Applied before static files to protect uploads and assets)
app.Use(async (context, next) =>
{
    context.Response.Headers.Append("X-Content-Type-Options", "nosniff");
    context.Response.Headers.Append("X-Frame-Options", "SAMEORIGIN");
    context.Response.Headers.Append("Referrer-Policy", "strict-origin-when-cross-origin");
    context.Response.Headers.Append("X-XSS-Protection", "1; mode=block");
    await next();
});

app.UseStaticFiles();

app.UseRouting();

// Request Localization Middleware
app.UseRequestLocalization();

app.UseSession();
app.UseAuthentication();
app.UseDomainAuthentication(); // Automatically signs in domain user without password!
app.UseAuthorization();

app.MapControllerRoute(
    name: "default",
    pattern: "{controller=Home}/{action=Index}/{id?}");

app.Run();
