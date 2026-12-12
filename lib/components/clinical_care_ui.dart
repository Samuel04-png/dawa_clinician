import 'package:pdf/widgets.dart' as pw show Barcode, BarcodeBar;
import 'package:audioplayers/audioplayers.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dawa_design_system.dart';

/// Motion for clinical screens: quick, quiet, and off under reduced motion.
abstract final class ClinicalMotion {
  static const fast = Duration(milliseconds: 140);
  static const standard = Duration(milliseconds: 220);
  static const slow = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;

  static Duration resolve(BuildContext context, Duration duration) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false
          ? Duration.zero
          : duration;
}

/// Haptics and sounds for the clinician app. Both are on by default and each
/// has its own switch in Settings. Sounds play only for meaningful moments:
/// a save, a milestone, an error. Taps and selections stay silent.
abstract final class ClinicalFeedback {
  static const _key = 'clinical_haptics_enabled';
  static const _soundKey = 'clinical_sound_enabled';
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> soundEnabled = ValueNotifier<bool>(true);
  static bool _loaded = false;
  static DateTime? _last;
  static DateTime? _lastSound;
  static AudioPlayer? _player;

  /// Tests record what would have played here instead of calling the platform.
  @visibleForTesting
  static void Function(String kind)? debugSink;

  /// Tests record sound assets here instead of playing them.
  @visibleForTesting
  static void Function(String asset)? debugSoundSink;

  /// The bundled sound for a feedback kind, or null for silent kinds.
  static String? soundFor(String kind) => switch (kind) {
        'success' => 'audios/sounds/notification_03.mp3',
        'milestone' => 'audios/sounds/notification_05.mp3',
        'error' => 'audios/sounds/error_notification.mp3',
        _ => null,
      };

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_key) ?? true;
      soundEnabled.value = prefs.getBool(_soundKey) ?? true;
    } catch (_) {}
  }

  static Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {}
  }

  static Future<void> setSoundEnabled(bool value) async {
    soundEnabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_soundKey, value);
    } catch (_) {}
  }

  static void tap() => _play('tap');
  static void select() => _play('select');
  static void success() => _play('success');
  static void milestone() => _play('milestone');
  static void warn() => _play('warn');
  static void error() => _play('error');

  @visibleForTesting
  static void reset() {
    _last = null;
    _lastSound = null;
  }

  static void _play(String kind) {
    unawaited(load());
    final now = DateTime.now();
    _sound(kind, now);
    if (!enabled.value) return;
    if (_last != null && now.difference(_last!) < const Duration(milliseconds: 120)) return;
    _last = now;
    final sink = debugSink;
    if (sink != null) return sink(kind);
    final Future<void> Function() call = switch (kind) {
      'select' => HapticFeedback.selectionClick,
      'success' || 'milestone' => HapticFeedback.mediumImpact,
      'error' => HapticFeedback.heavyImpact,
      _ => HapticFeedback.lightImpact,
    };
    unawaited(call().catchError((_) {}));
  }

  static void _sound(String kind, DateTime now) {
    final asset = soundFor(kind);
    if (asset == null || !soundEnabled.value) return;
    if (_lastSound != null && now.difference(_lastSound!) < const Duration(milliseconds: 600)) return;
    _lastSound = now;
    final sink = debugSoundSink;
    if (sink != null) return sink(asset);
    if (debugSink != null) return; // never touch the platform in tests
    unawaited(() async {
      try {
        final player = _player ??= AudioPlayer()
          ..setReleaseMode(ReleaseMode.stop);
        await player.stop();
        await player.play(AssetSource(asset), volume: 0.6);
      } catch (_) {
        // A missing speaker or codec never blocks the clinical action.
      }
    }());
  }
}

/// Colours for where a fact came from. DawaMom is violet, the clinic is the
/// brand blue. Dark values are kept beside the light ones.
abstract final class ClinicalSourceColors {
  static const dawaMom = Color(0xFF6D28D9);
  static const dawaMomBg = Color(0xFFF3EEFF);
  static const dawaMomDark = Color(0xFFC4B5FD);
  static const dawaMomBgDark = Color(0xFF2E1F4F);
  static const clinic = DawaTokens.brandPrimary;
  static const clinicBg = DawaTokens.brandPrimaryPale;
  static const clinicDark = Color(0xFFA5B8F3);
  static const clinicBgDark = Color(0xFF1B2747);
  static const stale = DawaTokens.statusWarningText;
  static const staleBg = DawaTokens.statusWarningBg;
  static const staleDark = Color(0xFFFCD34D);
  static const staleBgDark = Color(0xFF3B2A0B);

  static bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
  static Color fg(BuildContext c, {required bool fromApp}) => fromApp
      ? (_dark(c) ? dawaMomDark : dawaMom)
      : (_dark(c) ? clinicDark : clinic);
  static Color bg(BuildContext c, {required bool fromApp}) => fromApp
      ? (_dark(c) ? dawaMomBgDark : dawaMomBg)
      : (_dark(c) ? clinicBgDark : clinicBg);
}

/// "2 h ago", "yesterday", "3 days ago", "12 Nov".
String clinicalAgo(DateTime at, DateTime now) {
  final d = now.difference(at.toLocal());
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 7) return '${d.inDays} days ago';
  final local = at.toLocal();
  return DateFormat(local.year == now.year ? 'd MMM' : 'd MMM y').format(local);
}

/// A short, readable record code in place of a database id. Use only where
/// staff need something to read aloud; never as the patient's identity.
String shortRecordCode(String id, {bool fromApp = false}) {
  final hex = id.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  final tail = hex.length <= 4 ? hex : hex.substring(0, 4);
  return '${fromApp ? 'DM' : 'CL'}-${tail.toUpperCase()}';
}

/// The identifier staff see: the clinic's own patient ID when it is short
/// enough to read aloud, otherwise a short code. Never a raw database id.
String readableRecordId(String identifier, String id, {bool fromApp = false}) {
  final value = identifier.trim();
  if (value.isNotEmpty && value.length <= 18) return value;
  return shortRecordCode(value.isNotEmpty ? value : id, fromApp: fromApp);
}

/// Initials in a soft circle.
class ClinicalAvatar extends StatelessWidget {
  const ClinicalAvatar({super.key, required this.name, this.size = 40, this.fromApp = false});

  final String name;
  final double size;
  final bool fromApp;

  @override
  Widget build(BuildContext context) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.isEmpty ? '?' : words.take(2).map((w) => w.characters.first.toUpperCase()).join();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: ClinicalSourceColors.bg(context, fromApp: fromApp),
        ),
        child: Text(
          initials,
          style: TextStyle(
            fontSize: size * .36,
            fontWeight: FontWeight.w600,
            color: ClinicalSourceColors.fg(context, fromApp: fromApp),
          ),
        ),
      ),
    );
  }
}

/// A small rounded label.
class ClinicalChip extends StatelessWidget {
  const ClinicalChip({
    super.key,
    required this.label,
    required this.color,
    required this.background,
    this.icon,
    this.semanticLabel,
  });

  final String label;
  final Color color;
  final Color background;
  final IconData? icon;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
        label: semanticLabel ?? label,
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color, height: 1.3),
                ),
              ),
            ],
          ),
        ),
      );
}

/// Where a fact came from, and how old it is: "DawaMom · 2 h ago" in violet,
/// or "Clinic · yesterday" in blue.
class SourcePill extends StatelessWidget {
  const SourcePill({super.key, required this.fromApp, this.at, this.now});

  final bool fromApp;
  final DateTime? at;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final when = at == null ? null : clinicalAgo(at!, now ?? DateTime.now());
    final label = [fromApp ? 'DawaMom' : 'Clinic', if (when != null) when].join(' · ');
    return ClinicalChip(
      key: ValueKey(fromApp ? 'source-pill-dawamom' : 'source-pill-clinic'),
      label: label,
      icon: fromApp ? Icons.phone_iphone_rounded : Icons.local_hospital_outlined,
      color: ClinicalSourceColors.fg(context, fromApp: fromApp),
      background: ClinicalSourceColors.bg(context, fromApp: fromApp),
      semanticLabel: fromApp ? 'From the DawaMom app${when == null ? '' : ', $when'}' : 'Recorded at the clinic${when == null ? '' : ', $when'}',
    );
  }
}

/// "On DawaMom" (violet) or "Clinic record only" (blue).
class PatientSourceBadge extends StatelessWidget {
  const PatientSourceBadge({super.key, required this.onDawaMom});

  final bool onDawaMom;

  @override
  Widget build(BuildContext context) => ClinicalChip(
        key: ValueKey(onDawaMom ? 'badge-on-dawamom' : 'badge-clinic-only'),
        label: onDawaMom ? 'On DawaMom' : 'Clinic record only',
        icon: onDawaMom ? Icons.phone_iphone_rounded : Icons.folder_outlined,
        color: ClinicalSourceColors.fg(context, fromApp: onDawaMom),
        background: ClinicalSourceColors.bg(context, fromApp: onDawaMom),
      );
}

/// "Synced from DawaMom 2 h ago". Turns amber after 7 days so staff know to
/// confirm details with the mother.
class FreshnessLine extends StatelessWidget {
  const FreshnessLine({super.key, required this.syncedAt, this.now, this.prefix = 'Synced from DawaMom'});

  final DateTime? syncedAt;
  final DateTime? now;
  final String prefix;

  static bool isStale(DateTime? at, DateTime now) =>
      at == null || now.difference(at.toLocal()).inDays >= 7;

  @override
  Widget build(BuildContext context) {
    final current = now ?? DateTime.now();
    final stale = isStale(syncedAt, current);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = stale
        ? (dark ? ClinicalSourceColors.staleDark : ClinicalSourceColors.stale)
        : DawaTokens.textSecondary;
    final text = syncedAt == null
        ? '$prefix: not yet'
        : '$prefix ${clinicalAgo(syncedAt!, current)}${stale ? '. Confirm details with her.' : ''}';
    return Row(
      key: ValueKey(stale ? 'freshness-stale' : 'freshness-fresh'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(stale ? Icons.schedule_rounded : Icons.sync_rounded, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: TextStyle(fontSize: 12, color: color))),
      ],
    );
  }
}

/// One way to confirm a save across the clinician app: a success haptic and
/// a floating message with a check, so staff do not have to look for it.
void showClinicalSaved(BuildContext context, String message) {
  ClinicalFeedback.success();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF0F2E1C),
      content: Row(children: [
        // The check pops in so a nurse sees the save landed at a glance.
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.maybeDisableAnimationsOf(context) == true
              ? Duration.zero
              : const Duration(milliseconds: 420),
          curve: Curves.easeOutBack,
          builder: (context, t, child) =>
              Transform.scale(scale: t, child: child),
          child: const Icon(Icons.check_circle_rounded,
              color: Color(0xFF4ADE80), size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ]),
    ));
}

/// The error twin of [showClinicalSaved].
void showClinicalProblem(BuildContext context, String message) {
  ClinicalFeedback.error();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF3B0D0D),
      content: Row(children: [
        const Icon(Icons.error_outline_rounded, color: Color(0xFFFCA5A5), size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ]),
    ));
}

/// Where a screening is on its way from the device to the record.
enum ScanStage { captured, queued, uploading, analysing, ready, failed }

extension ScanStageCopy on ScanStage {
  String get label => switch (this) {
        ScanStage.captured => 'Captured',
        ScanStage.queued => 'Queued',
        ScanStage.uploading => 'Uploading',
        ScanStage.analysing => 'Analysing',
        ScanStage.ready => 'Ready',
        ScanStage.failed => 'Failed',
      };

  String get hint => switch (this) {
        ScanStage.captured => 'Image taken. Check it, then analyse.',
        ScanStage.queued => 'Saved on this device. Sends when online.',
        ScanStage.uploading => 'Sending to the device or server…',
        ScanStage.analysing => 'Reading the image. Keep this screen open.',
        ScanStage.ready => 'Result ready to review.',
        ScanStage.failed => 'Didn’t finish. You can try again.',
      };

  bool get busy => this == ScanStage.uploading || this == ScanStage.analysing;
}

/// One status line for Ultrasound, Cervical and Anemia: a coloured chip, a
/// five-step track and, when it failed, a Try again button.
class ScanStatusChip extends StatelessWidget {
  const ScanStatusChip({super.key, required this.stage, this.onRetry});

  final ScanStage stage;
  final VoidCallback? onRetry;

  static const _order = [
    ScanStage.captured,
    ScanStage.queued,
    ScanStage.uploading,
    ScanStage.analysing,
    ScanStage.ready,
  ];

  (Color fg, Color bg) get _tone => switch (stage) {
        ScanStage.ready => (DawaTokens.statusSuccessText, DawaTokens.statusSuccessBg),
        ScanStage.failed => (DawaTokens.statusDangerText, DawaTokens.statusDangerBg),
        ScanStage.queued => (DawaTokens.statusWarningText, DawaTokens.statusWarningBg),
        _ => (DawaTokens.brandPrimary, DawaTokens.brandPrimaryPale),
      };

  IconData get _icon => switch (stage) {
        ScanStage.captured => Icons.photo_camera_outlined,
        ScanStage.queued => Icons.schedule_rounded,
        ScanStage.uploading => Icons.cloud_upload_outlined,
        ScanStage.analysing => Icons.manage_search_rounded,
        ScanStage.ready => Icons.check_circle_rounded,
        ScanStage.failed => Icons.error_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = _tone;
    final reached = stage == ScanStage.failed ? -1 : _order.indexOf(stage);
    return Semantics(
      liveRegion: true,
      label: 'Scan status: ${stage.label}. ${stage.hint}',
      child: ExcludeSemantics(
        child: Wrap(
          key: ValueKey('scan-status-${stage.name}'),
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AnimatedContainer(
              duration: ClinicalMotion.standard,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (stage.busy)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                else
                  Icon(_icon, size: 14, color: fg),
                const SizedBox(width: 6),
                Text(stage.label,
                    style: DawaTextStyles.secondary.copyWith(
                        color: fg, fontWeight: FontWeight.w700, fontSize: 12)),
              ]),
            ),
            if (reached >= 0)
              Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < _order.length; i++)
                  AnimatedContainer(
                    duration: ClinicalMotion.standard,
                    margin: const EdgeInsets.only(right: 3),
                    width: i == reached ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i <= reached ? fg : DawaTokens.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ]),
            Text(stage.hint,
                style: DawaTextStyles.secondary
                    .copyWith(fontSize: 12, color: DawaTokens.textSecondary)),
            if (stage == ScanStage.failed && onRetry != null)
              TextButton.icon(
                key: const ValueKey('scan-status-retry'),
                onPressed: () {
                  ClinicalFeedback.tap();
                  onRetry!();
                },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Try again'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Draws a QR code with the barcode library bundled through `pdf`.
class ClinicalQrPainter extends CustomPainter {
  ClinicalQrPainter(this.data, {this.color = const Color(0xFF0F172A)});
  final String data;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final e in pw.Barcode.qrCode().make(data, width: size.width, height: size.height)) {
      if (e is pw.BarcodeBar && e.black) {
        canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(ClinicalQrPainter old) => old.data != data || old.color != color;
}
