// WinhanceHost CONFIG OUT.xml -- make an answer file from a Winhance configuration (.winhance, or
// an answer file Winhance made) with Winhance's own headless generator (IHeadlessCliService), the
// one Winhance.exe runs for
// --generate-autounattend. The Windows build it targets is the one the configuration names.
using Microsoft.Extensions.DependencyInjection;
using Winhance.Core.Features.Common.Interfaces;
using Winhance.Infrastructure.Extensions.DI;

if (args.Length != 2) { Console.Error.WriteLine("usage: WinhanceHost CONFIG OUT.xml"); return 2; }
var collection = new ServiceCollection().AddInfrastructureServices();
// Registered last, so they replace Winhance's own (see StandIns.cs).
collection.AddSingleton<IInteractiveUserService, WinhanceHost.NoInteractiveUser>();
collection.AddSingleton<ICatalogPowerExistenceFilter, WinhanceHost.KeepAllExisting>();
using var services = collection.BuildServiceProvider();
var cli = services.GetRequiredService<IHeadlessCliService>();
return await cli.GenerateAutounattendAsync(new HeadlessAutounattendRequest(args[1], ConfigPath: args[0]), Console.Out, Console.Error);
