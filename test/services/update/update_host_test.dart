import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/update/update_controller.dart';

void main() {
  ProviderContainer containerFor(AppConfig config) {
    final container = ProviderContainer(
      overrides: [appConfigProvider.overrideWithValue(config)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('production update checks ask the host that publishes builds', () {
    // Releases are published by the Python backend (/api/v1/app/*). Even when
    // the data host is overridden, update checks resolve to the licence base.
    const config = AppConfig(
      environment: Environment.production,
      apiBaseUrlOverride: 'https://data.example.com',
    );
    final container = containerFor(config);

    final updater = container.read(autoUpdaterProvider);

    expect(
      updater.service.client.baseUrl,
      'https://api.kontaa.kaascan.com',
    );
  });

  test('a development build keeps checking the server it was given', () {
    const config = AppConfig(environment: Environment.development);
    final container = containerFor(config);

    final updater = container.read(autoUpdaterProvider);

    expect(updater.service.client.baseUrl, 'http://localhost:8000');
  });

  test('an explicit update host wins over the production default', () {
    const config = AppConfig(
      environment: Environment.production,
      licenceApiBaseUrlOverride: 'https://updates.example.com/',
    );
    final container = containerFor(config);

    final updater = container.read(autoUpdaterProvider);

    expect(updater.service.client.baseUrl, 'https://updates.example.com');
  });
}
