// Stand-ins registered over two of Winhance's services (Program.cs).
using Winhance.Core.Features.Common.Catalog;
using Winhance.Core.Features.Common.Interfaces;

namespace WinhanceHost;

// Winhance's InteractiveUserService asks Windows for the signed-in account when it is created,
// which fails anywhere else, and services on the generator's path depend on it. Generating an
// answer file never uses it: here there is no signed-in user, and nothing is started as one.
internal sealed class NoInteractiveUser : IInteractiveUserService
{
    public bool IsOtsElevation => false;
    public string? InteractiveUserSid => null;
    public string InteractiveUserName => "";
    public string GetInteractiveUserFolderPath(Environment.SpecialFolder folder) => Environment.GetFolderPath(folder);
    public bool HasInteractiveUserToken => false;
    public Task<InteractiveProcessResult> RunProcessAsInteractiveUserAsync(string fileName, string arguments, Action<string>? onOutputLine = null, Action<string>? onErrorLine = null, CancellationToken cancellationToken = default, int timeoutMs = 300_000, Action<string>? onProgressLine = null) => throw new PlatformNotSupportedException();
    public Task<InteractiveProcessResult?> RunProcessAsShellUserAsync(string fileName, string arguments, Action<string>? onOutputLine = null, Action<string>? onErrorLine = null, CancellationToken cancellationToken = default, int timeoutMs = 300_000, Action<string>? onProgressLine = null) => throw new PlatformNotSupportedException();
    public void LaunchProcessAsInteractiveUser(string fileName, string arguments = "") => throw new PlatformNotSupportedException();
    public IShellRelaunchToken? CaptureShellRelaunchToken() => null;
}

// Winhance leaves out settings whose scheduled task or power setting is missing on the PC that
// runs it. The answer file is for another PC, a fresh Windows install, so every setting is kept;
// the script Winhance writes still checks each task on that PC and skips one it doesn't have.
// Which Windows builds a setting applies to is a separate check, and stays Winhance's.
internal sealed class KeepAllExisting : ICatalogPowerExistenceFilter
{
    public Task<IReadOnlyList<Setting>> FilterAsync(IReadOnlyList<Setting> settings) => Task.FromResult(settings);
}
