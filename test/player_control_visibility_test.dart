import 'package:flutter_test/flutter_test.dart';
import 'package:video_browser/app/modules/player/player_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('double-tap seek and playback actions preserve hidden controls', () {
    final controller = PlayerController();
    controller.showControls.value = false;

    controller.seekBy(10, revealControls: false);
    expect(controller.showControls.value, isFalse);

    controller.seekBy(-5, revealControls: false);
    expect(controller.showControls.value, isFalse);

    controller.togglePlay(revealControls: false);
    expect(controller.showControls.value, isFalse);
  });

  test('first tap during volume HUD dismisses HUD and shows controls, second tap hides', () {
    final controller = PlayerController();
    addTearDown(controller.onClose);

    controller.onVerticalDragRight(-40, 400);
    expect(controller.showVolumeHud.value, isTrue);
    expect(controller.showControls.value, isFalse);

    controller.toggleControls();
    expect(controller.showVolumeHud.value, isFalse);
    expect(controller.showControls.value, isTrue);

    controller.toggleControls();
    expect(controller.showControls.value, isFalse);
  });

  test('first tap during brightness HUD dismisses HUD and shows controls, second tap hides', () {
    final controller = PlayerController();
    addTearDown(controller.onClose);

    controller.onVerticalDragLeft(-40, 400);
    expect(controller.showBrightnessHud.value, isTrue);
    expect(controller.showControls.value, isFalse);

    controller.toggleControls();
    expect(controller.showBrightnessHud.value, isFalse);
    expect(controller.showControls.value, isTrue);

    controller.toggleControls();
    expect(controller.showControls.value, isFalse);
  });

  test('locked controls remain visible after vertical drag and tap clears HUD', () {
    final controller = PlayerController();
    addTearDown(controller.onClose);
    controller.controlsLocked.value = true;
    controller.showControls.value = true;

    controller.onVerticalDragRight(-20, 400);
    expect(controller.showVolumeHud.value, isTrue);
    expect(controller.showControls.value, isTrue);

    controller.toggleControls();
    expect(controller.showVolumeHud.value, isFalse);
    expect(controller.showControls.value, isTrue);
  });

  test('switching vertical drag side dismisses opposite HUD', () {
    final controller = PlayerController();
    addTearDown(controller.onClose);

    controller.onVerticalDragLeft(-20, 400);
    expect(controller.showBrightnessHud.value, isTrue);
    expect(controller.showVolumeHud.value, isFalse);

    controller.onVerticalDragRight(-20, 400);
    expect(controller.showBrightnessHud.value, isFalse);
    expect(controller.showVolumeHud.value, isTrue);
  });
}
