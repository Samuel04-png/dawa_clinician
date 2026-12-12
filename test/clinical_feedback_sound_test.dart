import 'package:clinician/components/clinical_care_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sounds = <String>[];
  final haptics = <String>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sounds.clear();
    haptics.clear();
    ClinicalFeedback.debugSink = haptics.add;
    ClinicalFeedback.debugSoundSink = sounds.add;
    ClinicalFeedback.reset();
    await ClinicalFeedback.load();
  });
  tearDown(() {
    ClinicalFeedback.debugSink = null;
    ClinicalFeedback.debugSoundSink = null;
  });

  test('sound is on by default and only meaningful moments make a sound', () {
    expect(ClinicalFeedback.soundEnabled.value, isTrue);
    ClinicalFeedback.tap();
    ClinicalFeedback.reset();
    ClinicalFeedback.select();
    expect(sounds, isEmpty);
    ClinicalFeedback.reset();
    ClinicalFeedback.success();
    expect(sounds, ['audios/sounds/notification_03.mp3']);
    ClinicalFeedback.reset();
    ClinicalFeedback.error();
    expect(sounds.last, 'audios/sounds/error_notification.mp3');
  });

  test('turning sound off keeps haptics', () async {
    await ClinicalFeedback.setSoundEnabled(false);
    ClinicalFeedback.success();
    expect(sounds, isEmpty);
    expect(haptics, ['success']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('clinical_sound_enabled'), isFalse);
    await ClinicalFeedback.setSoundEnabled(true);
  });
}
