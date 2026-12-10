import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/services/update/android_device_installer.dart';
import 'package:path/path.dart' as p;

class _FakeUpdateService extends AppUpdateService {
  _FakeUpdateService() : super(client: DioClient(config: const AppConfig()));

  String version = '1.8.0+1800';
  List<int> bytes = utf8.encode('release apk');
  int downloads = 0;

  @override
  Future<AppUpdateInfo> check({
    String? platform,
    String currentVersion = '',
  }) async => AppUpdateInfo(
    upToDate: false,
    currentVersion: currentVersion,
    platform: 'android',
    latestVersion: version,
    filename: 'kontaa-android.apk',
    sha256: sha256.convert(bytes).toString(),
  );

  @override
  Future<String> download(
    AppUpdateInfo info, {
    required String directory,
    void Function(int received, int total)? onProgress,
  }) async {
    downloads++;
    final file = File(p.join(directory, info.filename!));
    await file.writeAsBytes(bytes);
    onProgress?.call(bytes.length, bytes.length);
    return file.path;
  }
}

void main() {
  test('parses authorized, unauthorized, and offline ADB devices', () {
    final devices = AndroidUsbDevice.parseList('''
List of devices attached
phone-1 device usb:1-1 product:model_x model:model_x transport_id:1
phone-2 unauthorized usb:1-2
phone-3 offline usb:1-3
wireless-device device product:model_x model:model_x
* daemon started successfully *
''');

    expect(devices.map((device) => device.serial), [
      'phone-1',
      'phone-2',
      'phone-3',
    ]);
    expect(devices.map((device) => device.isAuthorized), [true, false, false]);
  });

  test(
    'reuses verified APK cache and replaces it when a release changes',
    () async {
      final support = await Directory.systemTemp.createTemp('kontaa-apk-cache');
      addTearDown(() => support.delete(recursive: true));
      final updates = _FakeUpdateService();
      final installer = AndroidDeviceInstaller(
        updates: updates,
        supportDirectory: support,
      );

      expect(await installer.prepareLatestApk(), '1.8.0+1800');
      expect(await installer.prepareLatestApk(), '1.8.0+1800');
      expect(updates.downloads, 1);

      updates.version = '1.8.1+1801';
      updates.bytes = utf8.encode('updated release apk');
      expect(await installer.prepareLatestApk(), '1.8.1+1801');
      expect(updates.downloads, 2);

      final cacheFiles = Directory(
        p.join(support.path, 'android-installer', 'apk-cache'),
      ).listSync(recursive: true).whereType<File>();
      expect(cacheFiles, hasLength(1));
      expect(await cacheFiles.single.readAsBytes(), updates.bytes);

      await cacheFiles.single.writeAsString('corrupted cache');
      expect(await installer.prepareLatestApk(), '1.8.1+1801');
      expect(updates.downloads, 3);
      final repairedCache = Directory(
        p.join(support.path, 'android-installer', 'apk-cache'),
      ).listSync(recursive: true).whereType<File>();
      expect(repairedCache, hasLength(1));
      expect(await repairedCache.single.readAsBytes(), updates.bytes);
    },
  );
}
