import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/services/update/android_device_installer.dart';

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
}
