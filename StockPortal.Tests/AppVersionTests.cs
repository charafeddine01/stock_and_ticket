using System;
using Xunit;
using StockPortal;

namespace StockPortal.Tests
{
    public class AppVersionTests
    {
        [Fact]
        public void AppVersion_Current_ShouldNotBeNullOrEmpty()
        {
            var version = AppVersion.Current;
            Assert.False(string.IsNullOrWhiteSpace(version));
            Assert.Contains(".", version);
        }

        [Fact]
        public void AppVersion_Current_ShouldMatchSemVerPattern()
        {
            var version = AppVersion.Current;
            var parts = version.Split('.');
            Assert.True(parts.Length >= 2, $"Expected at least major.minor but got {version}");
            Assert.True(int.TryParse(parts[0], out var major), "Major version should be numeric");
            Assert.True(int.TryParse(parts[1], out var minor), "Minor version should be numeric");
            if (parts.Length >= 3)
            {
                Assert.True(int.TryParse(parts[2], out var patch), "Patch version should be numeric");
            }
        }

        [Fact]
        public void RazorViews_ShouldNotContainLiteralVAtAppVersionSyntax()
        {
            // Find solution root
            var currentDir = new DirectoryInfo(AppContext.BaseDirectory);
            DirectoryInfo? projectRoot = null;
            while (currentDir != null)
            {
                if (File.Exists(Path.Combine(currentDir.FullName, "StockPortal.csproj")))
                {
                    projectRoot = currentDir;
                    break;
                }
                currentDir = currentDir.Parent;
            }

            Assert.NotNull(projectRoot);

            var viewsDir = Path.Combine(projectRoot.FullName, "Views");
            Assert.True(Directory.Exists(viewsDir), "Views directory must exist");

            var cshtmlFiles = Directory.GetFiles(viewsDir, "*.cshtml", SearchOption.AllDirectories);
            foreach (var file in cshtmlFiles)
            {
                var content = File.ReadAllText(file);
                // "v@AppVersion" is treated as an email address by Razor and renders literally
                Assert.DoesNotContain("v@AppVersion", content);
            }
        }
    }
}
