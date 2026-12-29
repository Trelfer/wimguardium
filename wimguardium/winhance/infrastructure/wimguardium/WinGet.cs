// Stand-ins for Winhance's WinGetComSession and WinGetDetectionService, which talk to winget
// through its Windows-only COM API (WindowsPackageManager.Interop, which builds only on Windows).
// Answer-file generation never asks winget anything: here there is no winget, so nothing is
// installed, found or missing. The generated file installs apps on the new PC, with its winget.
using Winhance.Core.Features.Common.Interfaces;
using Winhance.Core.Features.SoftwareApps.Interfaces;
using Winhance.Core.Features.SoftwareApps.Models;

namespace Winhance.Infrastructure.Features.SoftwareApps.Services.WinGet;

internal class WinGetComSession
{
    public WinGetComSession(ILogService logService) { }
    public object? PackageManager => null;
    public object? Factory => null;
    public bool ComInitTimedOut { get; set; }
    public bool IsReady() => false;
    public bool EnsureComInitialized() => false;
    public void Release() { }
    internal static bool IsServerRunning() => false;
    public void ResetFactory() { }
}

internal class WinGetDetectionService : IWinGetDetectionService
{
    public Task<HashSet<string>> GetInstalledPackageIdsAsync(CancellationToken cancellationToken = default) => Task.FromResult(new HashSet<string>());
    public Task<IReadOnlyList<WinGetInstalledPackage>?> GetInstalledPackagesAsync(CancellationToken cancellationToken = default) => Task.FromResult<IReadOnlyList<WinGetInstalledPackage>?>(null);
    public void InvalidateInstalledPackages() { }
    public Task<string?> GetInstallerTypeAsync(string packageId, CancellationToken cancellationToken = default) => Task.FromResult<string?>(null);
    public Task<IReadOnlyList<WinGetPackageMatch>> SearchPackagesAsync(string query, CancellationToken cancellationToken = default) => Task.FromResult<IReadOnlyList<WinGetPackageMatch>>([]);
    public Task<IReadOnlyCollection<string>> FindMissingPackageIdsAsync(IReadOnlyCollection<string> packageIds, CancellationToken cancellationToken = default) => Task.FromResult<IReadOnlyCollection<string>>([]);
}
