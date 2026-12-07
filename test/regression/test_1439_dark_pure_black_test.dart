/// The pure black dark theme (GitHub #459, setting `darkPureBlack`), computed on the real colors of the app themes:
///
/// 1. the page and the bars are black itself, the layers on them rise in the same order as in the usual dark theme,
///    the lines and the quiet text are the usual ones; the light theme is the same either way;
/// 2. the theme puts those layers on the scaffold, the app bar, the navigation bar and the surface roles;
/// 3. the text pairs keep at least 4.5:1 on every layer;
/// 4. the setting is off unless chosen, belongs to the device (not synced) and is told in a diagnostics bundle.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/diagnostics/diagnostics_bundle.dart';
import 'package:tsdm_client/features/sync/models/sync_settings.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/themes/app_surfaces.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/html/author_style.dart';

final class _FakeContext extends Fake implements BuildContext {}

const _black = Color(0xFF000000);

const _seeds = <String, Color?>{
  'default': null,
  'cyan': Color(0xFF069DC7),
  'pink': Color(0xFFE05C9A),
  'purple': Color(0xFF7C5CD6),
  'gray': Color(0xFF7A7A80),
};

void main() {
  for (final MapEntry(key: name, value: seed) in _seeds.entries) {
    group(name, () {
      test('black page and bars, the layers rise from it, lines and quiet text as usual', () {
        final usual = AppTheme.surfacesOf(seed, Brightness.dark);
        final s = AppTheme.surfacesOf(seed, Brightness.dark, pureBlack: true);
        expect(s.page, _black);
        expect(s.bar, _black);
        final layers = [s.page, s.card, s.inset, s.control].map((c) => c.computeLuminance()).toList();
        for (var i = 1; i < layers.length; i++) {
          expect(layers[i], greaterThan(layers[i - 1]), reason: 'layer $i');
        }
        // Every layer is darker than the one of the usual dark theme: nothing got brighter by asking for black.
        expect(s.card.computeLuminance(), lessThan(usual.card.computeLuminance()));
        expect(s.inset.computeLuminance(), lessThan(usual.inset.computeLuminance()));
        expect(s.control.computeLuminance(), lessThan(usual.control.computeLuminance()));
        expect(s.line, usual.line);
        expect(s.lineStrong, usual.lineStrong);
        expect(s.muted, usual.muted);
      });

      test('the light theme is the same either way', () {
        final usual = AppTheme.surfacesOf(seed, Brightness.light);
        final s = AppTheme.surfacesOf(seed, Brightness.light, pureBlack: true);
        expect(
          [s.page, s.card, s.inset, s.control, s.bar, s.line, s.lineStrong, s.muted],
          [
            usual.page,
            usual.card,
            usual.inset,
            usual.control,
            usual.bar,
            usual.line,
            usual.lineStrong,
            usual.muted,
          ],
        );
      });

      test('the theme is on those layers; without the setting it is the usual dark theme', () {
        final t = AppTheme.makeDark(_FakeContext(), seedColor: seed, fontFamily: '', pureBlack: true);
        final s = t.extension<AppSurfaces>()!;
        expect(t.scaffoldBackgroundColor, _black);
        expect(t.appBarTheme.backgroundColor, _black);
        expect(t.navigationBarTheme.backgroundColor, _black);
        expect(t.colorScheme.surface, _black);
        expect(t.colorScheme.surfaceContainer, s.card);
        expect(t.colorScheme.surfaceContainerHigh, s.inset);
        expect(t.colorScheme.surfaceContainerHighest, s.control);
        expect(t.cardTheme.color, s.card);
        expect(t.dialogTheme.backgroundColor, s.card);

        final usual = AppTheme.makeDark(_FakeContext(), seedColor: seed, fontFamily: '');
        expect(usual.scaffoldBackgroundColor, AppTheme.surfacesOf(seed, Brightness.dark).page);
        expect(usual.scaffoldBackgroundColor, isNot(_black));
        // The accents are the seed's, whatever the ground.
        expect(t.colorScheme.primary, usual.colorScheme.primary);
        expect(t.colorScheme.onSurface, usual.colorScheme.onSurface);
      });

      test('text pairs are at least 4.5:1 on every layer', () {
        final t = AppTheme.makeDark(_FakeContext(), seedColor: seed, fontFamily: '', pureBlack: true);
        final s = t.extension<AppSurfaces>()!;
        final scheme = t.colorScheme;
        for (final MapEntry(key: layer, value: bg) in {
          'page': s.page,
          'card': s.card,
          'inset': s.inset,
          'control': s.control,
        }.entries) {
          for (final MapEntry(key: text, value: fg) in {
            'body': scheme.onSurface,
            'secondary': scheme.onSurfaceVariant,
            'meta': s.muted,
            'primary': scheme.primary,
          }.entries) {
            expect(contrastRatio(fg, bg), greaterThanOrEqualTo(4.5), reason: '$name $text on $layer');
          }
        }
      });
    });
  }

  test('the setting: off unless chosen, of this device, told in a diagnostics bundle', () {
    expect(SettingsKeys.darkPureBlack.defaultValue, isFalse);
    expect(syncedSettings.map((s) => s.key), isNot(contains(SettingsKeys.darkPureBlack)));
    expect(diagnosticSettingNames, contains('darkPureBlack'));
  });
}
