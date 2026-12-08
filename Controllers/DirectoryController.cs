using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Rendering;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using StockPortal.Data;
using StockPortal.Models;
using StockPortal.Services;

namespace StockPortal.Controllers
{
    public class DirectoryController : Controller
    {
        private readonly StockDbContext _context;
        private readonly ICurrentUserService _currentUserService;
        private readonly IPasswordHasher<User> _passwordHasher;
        private readonly IClientIdentityService? _clientIdentityService;

        public DirectoryController(StockDbContext context, ICurrentUserService currentUserService, IPasswordHasher<User>? passwordHasher = null, IClientIdentityService? clientIdentityService = null)
        {
            _context = context;
            _currentUserService = currentUserService;
            _passwordHasher = passwordHasher ?? new PasswordHasher<User>();
            _clientIdentityService = clientIdentityService;
        }

        /// <summary>
        /// Resolves the active client or domain username from the centralized identity service.
        /// </summary>
        private string GetRequestDomainUser()
        {
            // Prioritize server-verified authenticated identity / centralized client username
            string? rawUser = _currentUserService.GetDomainUser();
            if (string.IsNullOrWhiteSpace(rawUser) && _clientIdentityService != null)
            {
                rawUser = _clientIdentityService.GetClientUsername();
            }
            if (string.IsNullOrWhiteSpace(rawUser))
            {
                rawUser = HttpContext?.User?.FindFirst("DomainUser")?.Value ?? HttpContext?.User?.Identity?.Name;
            }
            if (string.IsNullOrWhiteSpace(rawUser) && HttpContext != null && NetworkInfoHelper.IsLocalRequest(HttpContext))
            {
                rawUser = AppClientIdentity.CurrentPcUsername;
            }

            return AppClientIdentity.NormalizeUsername(rawUser);
        }

        /// <summary>
        /// Handshake validation on each RBAC action:
        /// 1. Ensures the caller is authenticated as an Admin.
        /// 2. Performs a live database handshake against the physical domain identity to confirm the user is actively registered and has role ADMIN directly in the database.
        /// If the database role is changed to non-admin, the handshake immediately rejects.
        /// </summary>
        public async Task<bool> ValidateRbacHandshakeAsync()
        {
            // 1. Current user service authorization guard
            if (!_currentUserService.CanManageUsers())
            {
                return false;
            }

            // 2. Resolve domain user
            var domainUser = GetRequestDomainUser();
            var callerId = _currentUserService.GetUserId();

            // 3. Live Database Handshake (fresh query, bypassing cached claims)
            if (await _context.Users.AnyAsync())
            {
                var search = domainUser.ToLowerInvariant();
                var dbUser = await _context.Users
                    .AsNoTracking()
                    .FirstOrDefaultAsync(u =>
                        (callerId > 0 && u.Id == callerId) ||
                        (u.DomainUser != null && u.DomainUser.ToLower() == search) ||
                        (u.FullName != null && u.FullName.ToLower() == search)
                    );

                if (dbUser == null || dbUser.IsActive != true)
                {
                    return false;
                }

                var role = dbUser.Role?.Trim().ToUpperInvariant() ?? "";
                bool isDbAdmin = role == SystemRoles.Admin ||
                                 role == "ADMINISTRATOR" ||
                                 role.Contains("ADMIN") ||
                                 role.Contains("SYSADMIN");

                if (!isDbAdmin)
                {
                    return false;
                }

                ViewBag.HandshakeUser = dbUser.FullName ?? dbUser.DomainUser ?? domainUser;
                ViewBag.HandshakeDomain = domainUser;
            }
            else
            {
                ViewBag.HandshakeUser = _currentUserService.GetFullName();
                ViewBag.HandshakeDomain = domainUser;
            }

            return true;
        }

        // GET: Directory
        public async Task<IActionResult> Index(string? departmentFilter = null, string? tab = null)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            ViewBag.Users = await _context.Users.Include(u => u.Department).OrderBy(u => u.FullName).ToListAsync();
            ViewBag.Rooms = await _context.Rooms.OrderBy(r => r.Floor).ThenBy(r => r.RoomNo).ToListAsync();

            var suppliersQuery = await _context.Suppliers.OrderBy(s => s.Name).ToListAsync();
            if (!string.IsNullOrWhiteSpace(departmentFilter) && departmentFilter != "All")
            {
                suppliersQuery = suppliersQuery.Where(s => s.SupportsDepartment(departmentFilter)).ToList();
            }
            ViewBag.Suppliers = suppliersQuery;
            ViewBag.DepartmentFilter = departmentFilter ?? "All";
            ViewBag.ActiveTab = string.IsNullOrWhiteSpace(tab) ? "users" : tab.Trim().ToLowerInvariant();
            ViewBag.Departments = await _context.Departments.Include(d => d.HeadUser).OrderBy(d => d.Name).ToListAsync();
            ViewBag.AvailableRoles = SystemRoles.All;
            ViewBag.AvailableTeams = MaintenanceTeams.All;
            ViewBag.CanManageUsers = _currentUserService.CanManageUsers();
            ViewBag.UserTeam = _currentUserService.GetMaintenanceTeam();

            return View();
        }

        // POST: Directory/CreateUser
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> CreateUser(User user, string? initialPassword = null)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (!string.IsNullOrWhiteSpace(user.FullName))
            {
                user.IsActive = true;
                if (!string.IsNullOrWhiteSpace(user.DomainUser))
                {
                    user.DomainUser = user.DomainUser.Trim();
                }
                user.Role = string.IsNullOrWhiteSpace(user.Role) ? SystemRoles.EndUser : user.Role.Trim().ToUpperInvariant();
                if (user.Role == SystemRoles.Maintenance)
                {
                    if (Request != null && Request.HasFormContentType)
                    {
                        bool ReadBool(string key, bool fallback)
                        {
                            if (Request.Form.TryGetValue(key, out var vals))
                            {
                                return vals.Any(v => 
                                    string.Equals(v, "true", StringComparison.OrdinalIgnoreCase) || 
                                    string.Equals(v, "on", StringComparison.OrdinalIgnoreCase) || 
                                    string.Equals(v, "1", StringComparison.OrdinalIgnoreCase));
                            }
                            return fallback;
                        }

                        user.CanPrintAssetTags = ReadBool("CanPrintAssetTags", user.CanPrintAssetTags);
                        user.CanEditAssetTags = ReadBool("CanEditAssetTags", user.CanEditAssetTags);
                        user.CanAccessTeamAnalytics = ReadBool("CanAccessTeamAnalytics", user.CanAccessTeamAnalytics);
                        user.CanViewOwnAnalytics = ReadBool("CanViewOwnAnalytics", user.CanViewOwnAnalytics);
                    }
                }
                else if (user.Role == SystemRoles.Admin)
                {
                    user.MaintenanceTeam = null;
                    user.CanPrintAssetTags = true;
                    user.CanEditAssetTags = true;
                    user.CanAccessTeamAnalytics = true;
                    user.CanViewOwnAnalytics = true;
                }
                else
                {
                    user.MaintenanceTeam = null;
                    user.CanPrintAssetTags = false;
                    user.CanEditAssetTags = false;
                    user.CanAccessTeamAnalytics = false;
                    user.CanViewOwnAnalytics = false;
                }

                string passToHash = !string.IsNullOrWhiteSpace(initialPassword) 
                    ? initialPassword 
                    : ((user.Role == SystemRoles.Admin) ? "Admin@123" : "Solvis@2026");
                user.PasswordHash = _passwordHasher.HashPassword(user, passToHash);

                _context.Users.Add(user);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"User {user.FullName} (Username: {user.DomainUser}, Role: {user.Role}) registered successfully with password authentication & auto-login enabled.";
            }
            return RedirectToAction(nameof(Index), new { tab = "users" });
        }

        // POST: Directory/ResetPassword
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> ResetPassword(int id, string newPassword, string confirmPassword)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (string.IsNullOrWhiteSpace(newPassword) || newPassword.Length < 6)
            {
                TempData["ErrorMessage"] = "Password must be at least 6 characters.";
                return RedirectToAction(nameof(Index), new { tab = "users" });
            }

            if (newPassword != confirmPassword)
            {
                TempData["ErrorMessage"] = "Passwords do not match.";
                return RedirectToAction(nameof(Index), new { tab = "users" });
            }

            var user = await _context.Users.FindAsync(id);
            if (user == null)
            {
                return NotFound();
            }

            user.PasswordHash = _passwordHasher.HashPassword(user, newPassword);
            await _context.SaveChangesAsync();

            TempData["SuccessMessage"] = $"Password for {user.FullName} ({user.DomainUser}) was successfully reset.";
            return RedirectToAction(nameof(Index), new { tab = "users" });
        }

        // POST: Directory/UpdateUserRole
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> UpdateUserRole(
            int id, 
            string role, 
            string? maintenanceTeam,
            bool canPrintAssetTags = false,
            bool canEditAssetTags = false,
            bool canAccessTeamAnalytics = false,
            bool canViewOwnAnalytics = false)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (Request != null && Request.HasFormContentType)
            {
                bool ReadBool(string key, bool fallback)
                {
                    if (Request.Form.TryGetValue(key, out var vals))
                    {
                        return vals.Any(v => 
                            string.Equals(v, "true", StringComparison.OrdinalIgnoreCase) || 
                            string.Equals(v, "on", StringComparison.OrdinalIgnoreCase) || 
                            string.Equals(v, "1", StringComparison.OrdinalIgnoreCase));
                    }
                    return fallback;
                }

                canPrintAssetTags = ReadBool("canPrintAssetTags", canPrintAssetTags);
                canEditAssetTags = ReadBool("canEditAssetTags", canEditAssetTags);
                canAccessTeamAnalytics = ReadBool("canAccessTeamAnalytics", canAccessTeamAnalytics);
                canViewOwnAnalytics = ReadBool("canViewOwnAnalytics", canViewOwnAnalytics);
            }

            var user = await _context.Users.FindAsync(id);
            if (user != null)
            {
                user.Role = string.IsNullOrWhiteSpace(role) ? SystemRoles.EndUser : role.Trim().ToUpperInvariant();
                if (user.Role == SystemRoles.Maintenance)
                {
                    user.MaintenanceTeam = maintenanceTeam;
                    user.CanPrintAssetTags = canPrintAssetTags;
                    user.CanEditAssetTags = canEditAssetTags;
                    user.CanAccessTeamAnalytics = canAccessTeamAnalytics;
                    user.CanViewOwnAnalytics = canViewOwnAnalytics;
                }
                else if (user.Role == SystemRoles.Admin)
                {
                    user.MaintenanceTeam = null;
                    user.CanPrintAssetTags = true;
                    user.CanEditAssetTags = true;
                    user.CanAccessTeamAnalytics = true;
                    user.CanViewOwnAnalytics = true;
                }
                else
                {
                    user.MaintenanceTeam = null;
                    user.CanPrintAssetTags = false;
                    user.CanEditAssetTags = false;
                    user.CanAccessTeamAnalytics = false;
                    user.CanViewOwnAnalytics = false;
                }
                _context.Update(user);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"User {user.FullName} role and permissions updated.";
            }
            return RedirectToAction(nameof(Index), new { tab = "users" });
        }

        // POST: Directory/ToggleUserStatus
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> ToggleUserStatus(int id)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            var user = await _context.Users.FindAsync(id);
            if (user != null)
            {
                user.IsActive = !(user.IsActive ?? true);
                _context.Update(user);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"User {user.FullName} status set to {(user.IsActive == true ? "Active" : "Inactive")}.";
            }
            return RedirectToAction(nameof(Index), new { tab = "users" });
        }

        // POST: Directory/CreateRoom
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> CreateRoom(Room room)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (room.RoomNo.HasValue && room.Floor.HasValue)
            {
                _context.Rooms.Add(room);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"Room {room.RoomNo} (Floor {room.Floor}) created.";
            }
            return RedirectToAction(nameof(Index), new { tab = "rooms" });
        }

        // POST: Directory/DeleteRoom
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> DeleteRoom(int id)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            var room = await _context.Rooms.Include(r => r.Assets).FirstOrDefaultAsync(r => r.Id == id);
            if (room != null)
            {
                if (room.Assets.Any())
                {
                    TempData["ErrorMessage"] = $"Cannot delete Room {room.RoomNo} because it has {room.Assets.Count} assets assigned to it.";
                }
                else
                {
                    _context.Rooms.Remove(room);
                    await _context.SaveChangesAsync();
                    TempData["SuccessMessage"] = $"Room {room.RoomNo} deleted.";
                }
            }
            return RedirectToAction(nameof(Index), new { tab = "rooms" });
        }

        // POST: Directory/CreateSupplier
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> CreateSupplier(Supplier supplier, string[]? selectedDepartments = null)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (!string.IsNullOrWhiteSpace(supplier.Name))
            {
                supplier.IsActive = true;
                supplier.DepartmentList = (selectedDepartments != null && selectedDepartments.Length > 0)
                    ? selectedDepartments.Distinct().ToList()
                    : new List<string>();

                _context.Suppliers.Add(supplier);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"Supplier {supplier.Name} created successfully with departments: {(supplier.DepartmentList.Any() ? string.Join(", ", supplier.DepartmentList) : "Common to All")}.";
            }
            return RedirectToAction(nameof(Index), new { tab = "suppliers" });
        }

        // POST: Directory/EditSupplier
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> EditSupplier(
            int id, 
            string name, 
            int? type, 
            string[]? selectedDepartments, 
            bool? isActive,
            string? focalPointName = null,
            string? focalPointPosition = null,
            string? focalPointPhone1 = null,
            string? focalPointPhone2 = null,
            string? focalPointEmail = null)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            var supplier = await _context.Suppliers.FindAsync(id);
            if (supplier != null)
            {
                if (!string.IsNullOrWhiteSpace(name))
                {
                    supplier.Name = name.Trim();
                }
                if (type.HasValue)
                {
                    supplier.Type = type.Value;
                }
                if (isActive.HasValue)
                {
                    supplier.IsActive = isActive.Value;
                }
                supplier.DepartmentList = (selectedDepartments != null && selectedDepartments.Length > 0)
                    ? selectedDepartments.Distinct().ToList()
                    : new List<string>();

                supplier.FocalPointName = focalPointName?.Trim();
                supplier.FocalPointPosition = focalPointPosition?.Trim();
                supplier.FocalPointPhone1 = focalPointPhone1?.Trim();
                supplier.FocalPointPhone2 = focalPointPhone2?.Trim();
                supplier.FocalPointEmail = focalPointEmail?.Trim();

                _context.Update(supplier);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"Supplier {supplier.Name} updated successfully with departments: {(supplier.DepartmentList.Any() ? string.Join(", ", supplier.DepartmentList) : "Common to All")}.";
            }
            return RedirectToAction(nameof(Index), new { tab = "suppliers" });
        }

        // POST: Directory/ToggleSupplierStatus
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> ToggleSupplierStatus(int id)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            var supplier = await _context.Suppliers.FindAsync(id);
            if (supplier != null)
            {
                supplier.IsActive = !(supplier.IsActive ?? true);
                _context.Update(supplier);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"Supplier {supplier.Name} set to {(supplier.IsActive == true ? "Active" : "Inactive")}.";
            }
            return RedirectToAction(nameof(Index), new { tab = "suppliers" });
        }

        // GET: Directory/GetSuppliersByDepartment
        [HttpGet]
        public async Task<IActionResult> GetSuppliersByDepartment(string? department)
        {
            var list = await _context.Suppliers.Where(s => s.IsActive == true).OrderBy(s => s.Name).ToListAsync();
            if (!string.IsNullOrWhiteSpace(department))
            {
                list = list.Where(s => s.SupportsDepartment(department)).ToList();
            }
            return Json(list.Select(s => new {
                id = s.Id,
                name = s.Name,
                type = s.Type,
                typeName = s.TypeName,
                departments = s.DepartmentList,
                focalPointName = s.FocalPointName,
                focalPointPosition = s.FocalPointPosition,
                focalPointPhone1 = s.FocalPointPhone1,
                focalPointPhone2 = s.FocalPointPhone2,
                focalPointEmail = s.FocalPointEmail
            }));
        }

        // POST: Directory/CreateDepartment
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> CreateDepartment(Department department)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            if (!string.IsNullOrWhiteSpace(department.Name))
            {
                _context.Departments.Add(department);
                await _context.SaveChangesAsync();
                TempData["SuccessMessage"] = $"Department {department.Name} created.";
            }
            return RedirectToAction(nameof(Index), new { tab = "depts" });
        }

        // POST: Directory/DeleteDepartment
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> DeleteDepartment(int id)
        {
            if (!await ValidateRbacHandshakeAsync()) return Forbid();

            var dept = await _context.Departments.Include(d => d.Users).FirstOrDefaultAsync(d => d.Id == id);
            if (dept != null)
            {
                if (dept.Users.Any())
                {
                    TempData["ErrorMessage"] = $"Cannot delete Department {dept.Name} because it has {dept.Users.Count} active users.";
                }
                else
                {
                    _context.Departments.Remove(dept);
                    await _context.SaveChangesAsync();
                    TempData["SuccessMessage"] = $"Department {dept.Name} removed.";
                }
            }
            return RedirectToAction(nameof(Index), new { tab = "depts" });
        }
    }
}
