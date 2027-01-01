import 'dart:async';
import 'dart:io';

import 'package:cucusys/core/server_cli.dart';

Future<void> main(List<String> args) async {
  await runZonedGuarded(
    () async {
      final cli = CucuSysServerCli();
      final code = await cli.run(args);
      exit(code);
    },
    (error, stack) {
      stderr.writeln('[cucusys-server] Error asíncrono aislado: $error');
    },
  );
}
