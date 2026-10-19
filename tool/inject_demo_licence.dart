// ignore_for_file: avoid_print
import 'dart:io';

import 'package:rssms/data/local/app_data.dart';
import 'package:rssms/domain/models/licence.dart';
import 'package:rssms/services/licence/offline_licence.dart';
import 'package:uuid/uuid.dart';

Future<void> main(List<String> args) async {
  final publicKeyPem = File('assets/keys/public.pem').readAsStringSync();
  final codec = OfflineLicenceCodec(publicKeyPem: publicKeyPem);
  final key = File('assets/demo/demo.lic').readAsStringSync().trim();
  final result = await codec.read(key);
  if (!result.isValid) {
    print('bad key: ${result.error}');
    exitCode = 1;
    return;
  }
  final appData = await AppData.open();
  final now = DateTime.now().toUtc();
  final licence = Licence(
    id: const Uuid().v4(),
    key: key,
    payload: result.payload!,
    signature: result.signature!,
    activatedAt: now,
    installId: (await appData.school.installIdentity()).installId,
    machineId: (await appData.school.installIdentity()).machineId,
  );
  await appData.licences.install(licence);
  await appData.close();
  print('demo licence installed');
  exit(0);
}
