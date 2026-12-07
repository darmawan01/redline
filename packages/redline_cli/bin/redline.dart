import 'dart:io';
import 'package:redline_cli/redline_cli.dart';

Future<void> main(List<String> args) async {
  try {
    if (args.isEmpty || args.first != 'serve') throw const FormatException('Expected serve');
    var port = 7878;
    var root = '.';
    for (var i = 1; i < args.length; i += 2) {
      if (i + 1 >= args.length) throw const FormatException('Missing option value');
      switch (args[i]) {
        case '--port': port = int.parse(args[i + 1]);
        case '--root': root = args[i + 1];
        default: throw FormatException('Unknown option: ${args[i]}');
      }
    }
    if (port < 0 || port > 65535) throw const FormatException('Invalid port');
    final server = await serve(CommentStore(root), port: port);
    stdout.writeln('redline listening on http://127.0.0.1:${server.port} (root: ${Directory(root).absolute.path})');
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\nUsage: redline serve --port 7878 --root <dir>');
    exitCode = 64;
  }
}
