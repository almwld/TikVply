import 'package:flutter_test/flutter_test.dart';
import 'package:tikvply/services/video_playback_coordinator.dart';

void main() {
  group('VideoPlaybackCoordinator', () {
    test('stops the previous engine before granting the next lease', () async {
      final mxOwner = Object();
      final legacyOwner = Object();
      var mxStopped = false;

      await VideoPlaybackCoordinator.acquire(mxOwner, () async {
        mxStopped = true;
      });
      await VideoPlaybackCoordinator.acquire(legacyOwner, () async {});

      expect(mxStopped, isTrue);
      expect(VideoPlaybackCoordinator.owns(mxOwner), isFalse);
      expect(VideoPlaybackCoordinator.owns(legacyOwner), isTrue);
      await VideoPlaybackCoordinator.release(legacyOwner);
    });

    test('stale release cannot clear the current engine lease', () async {
      final currentOwner = Object();
      final staleOwner = Object();

      await VideoPlaybackCoordinator.acquire(currentOwner, () async {});
      await VideoPlaybackCoordinator.release(staleOwner);

      expect(VideoPlaybackCoordinator.owns(currentOwner), isTrue);
      await VideoPlaybackCoordinator.release(currentOwner);
    });

    test('release waits for native player teardown', () async {
      final owner = Object();
      var stopped = false;

      await VideoPlaybackCoordinator.acquire(owner, () async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        stopped = true;
      });
      await VideoPlaybackCoordinator.release(owner);

      expect(stopped, isTrue);
      expect(VideoPlaybackCoordinator.owns(owner), isFalse);
    });
  });
}
