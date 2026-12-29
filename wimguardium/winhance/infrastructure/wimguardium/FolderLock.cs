// Stand-in for Winhance's FolderLock, which makes Windows account IDs (SecurityIdentifier) as it
// loads: that only works on Windows. Answer-file generation reads one thing from it,
// IcaclsGrantArguments (the permissions the generated script gives Winhance's folder), and it is
// the text FolderLock builds from its RootGrants: SYSTEM and Administrators full control, Users
// read and run, by their fixed well-known IDs. winhance-build checks that a new Winhance release
// still has exactly those grants (folderlock-grants.expected) before it builds it. Everything else
// changes permissions on a live PC and isn't available here.
using Winhance.Core.Features.Common.Helpers;
using Winhance.Core.Features.Common.Interfaces;

namespace Winhance.Infrastructure.Features.Common.Utilities;

internal static class FolderLock
{
    public static string DefaultRoot => AppDataPaths.InstalledMachineRoot;

    public static string IcaclsGrantArguments =>
        "'*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX'";

    public static bool IsElevated() => false;
    public static int Run(string root, bool apply, ILogService log) => throw new PlatformNotSupportedException();
    public static bool EnsurePrivateFolder(string path, ILogService log) => throw new PlatformNotSupportedException();
    public static bool EnsureProtectedPictureDestination(string path, ILogService log) => throw new PlatformNotSupportedException();
    public static bool CanBeChangedByOthers(string path) => true;
}
