import 'dart:io';
import 'package:redline_cli/redline_cli.dart';

Future<void> main(List<String> args) async {
  try {
    if (args.isEmpty || !['serve', 'init', 'mcp', 'preview'].contains(args.first)) {
      throw const FormatException('Expected serve, init, mcp or preview');
    }
    final command = args.first;
    if (command == 'preview') {
      exitCode = await runPreview(PreviewOptions.parse(args.sublist(1)));
      return;
    }
    var port = 7878;
    var root = '.';
    var companion = false;
    var local = false;
    var sidecar = Uri.parse('http://127.0.0.1:7878');
    String? nudge;
    String? appRoot;
    final watches = <Directory>[];
    for (var i = 1; i < args.length; i++) {
      if (args[i] == '--companion' && command == 'init') {
        companion = true;
        continue;
      }
      if (args[i] == '--local' && command == 'init') {
        local = true;
        continue;
      }
      if (i + 1 >= args.length) throw const FormatException('Missing option value');
      final option = args[i];
      final value = args[++i];
      switch (option) {
        case '--port' when command == 'serve': port = int.parse(value);
        case '--root': root = value;
        case '--app' when command == 'init': appRoot = value;
        case '--sidecar' when command == 'mcp':
          sidecar = Uri.parse(value);
          if (sidecar.scheme != 'http' || sidecar.host.isEmpty || sidecar.hasFragment || sidecar.hasQuery) {
            throw const FormatException('--sidecar must be an HTTP URL');
          }
        case '--watch' when command == 'serve': watches.add(Directory(value));
        case '--nudge' when command == 'serve': nudge = value;
        default: throw FormatException('Unknown option: $option');
      }
    }
    if (command == 'init') {
      stdout.writeln(initPackage(root, companion: companion, appRoot: appRoot, local: local));
      return;
    }
    if (command == 'mcp') {
      await serveMcp(CommentStore(resolveStoreRoot(root)), stdin, stdout, sidecar: sidecar);
      await stdout.flush();
      return;
    }
    if (port < 0 || port > 65535) throw const FormatException('Invalid port');
    if (watches.isNotEmpty != (nudge != null)) {
      throw const FormatException('--watch and --nudge must be supplied together');
    }
    ReloadWatcher? watcher;
    if (nudge != null) {
      watcher = ReloadWatcher.watch(watches, File(nudge), onError: (error) => stderr.writeln('Reload watcher: $error'));
    }
    HttpServer server;
    try {
      server = await serve(CommentStore(root), port: port);
    } catch (_) {
      await watcher?.close();
      rethrow;
    }
    Future<void> stop(ProcessSignal signal) async {
      await watcher?.close();
      await server.close(force: true);
      exit(0);
    }
    ProcessSignal.sigint.watch().listen(stop);
    ProcessSignal.sigterm.watch().listen(stop);
    stdout.writeln('redline listening on http://127.0.0.1:${server.port} (root: ${Directory(root).absolute.path})');
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\nUsage: redline init [--companion] [--local] [--app <dir>] [--root <dir>]\n'
        '       redline serve [--port 7878] [--root <dir>] [--watch <dir> ... --nudge <file>]\n'
        '       redline mcp [--root <dir>] [--sidecar http://127.0.0.1:7878]\n'
        '       redline preview [--app <dir>] [--port 7878] [--flutter <binary>]\n'
        '                       [--web-server] [--no-sidecar] [--seed-lock] [-- <flutter args>]\n'
        '       redline preview --in-app [--redline <redline checkout>] [--port 7878] [--flutter <binary>]\n'
        '                       [--web-server] [--no-sidecar] [-- <flutter args>]');
    exitCode = 64;
  } on FileSystemException catch (error) {
    stderr.writeln('redline: ${error.message} (${error.path})');
    exitCode = 1;
  } on SocketException catch (error) {
    stderr.writeln('redline: ${error.message}');
    exitCode = 1;
  } on PreviewException catch (error) {
    stderr.writeln('redline: $error');
    exitCode = 1;
  } on ProcessException catch (error) {
    stderr.writeln('redline: Could not run ${error.executable}: ${error.message}');
    exitCode = 1;
  }
}
