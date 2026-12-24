import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spoticlone/domain/models/lyrics_line.dart';
import 'package:spoticlone/domain/models/track.dart';
import 'package:spoticlone/domain/models/playlist.dart';
import 'package:spoticlone/main.dart';
import 'package:spoticlone/presentation/providers/library_provider.dart';
import 'package:spoticlone/presentation/providers/navigation_provider.dart';
import 'package:spoticlone/presentation/screens/library_screen.dart';

void main() {
  test('LyricsLine parser parses standard LRC format correctly', () {
    const lrc = '''[00:05.12] First line of song
[00:15.30] Second line of song
[01:02.00] Third line of song''';

    final lines = LyricsLine.parseLrc(lrc);
    expect(lines.length, equals(3));
    expect(lines[0].text, equals('First line of song'));
    expect(lines[0].timestamp.inSeconds, equals(5));
    expect(lines[1].text, equals('Second line of song'));
    expect(lines[1].timestamp.inSeconds, equals(15));
    expect(lines[2].text, equals('Third line of song'));
    expect(lines[2].timestamp.inSeconds, equals(62));
  });

  test('Track model serialization and copyWith work', () {
    const track = Track(
      id: 'test-1',
      title: 'Test Song',
      artist: 'Test Artist',
      album: 'Test Album',
      duration: Duration(minutes: 3),
      coverUrl: 'https://example.com/cover.jpg',
    );

    final json = track.toJson();
    final deserialized = Track.fromJson(json);

    expect(deserialized.id, equals('test-1'));
    expect(deserialized.title, equals('Test Song'));
    expect(deserialized.duration.inSeconds, equals(180));

    final updated = track.copyWith(title: 'Updated Title', isLiked: true);
    expect(updated.title, equals('Updated Title'));
    expect(updated.isLiked, isTrue);
  });

  test('Playlist model calculates total duration correctly', () {
    const track1 = Track(
      id: '1',
      title: 'T1',
      artist: 'A1',
      album: 'Alb1',
      duration: Duration(seconds: 120),
      coverUrl: '',
    );
    const track2 = Track(
      id: '2',
      title: 'T2',
      artist: 'A2',
      album: 'Alb2',
      duration: Duration(seconds: 180),
      coverUrl: '',
    );

    final playlist = Playlist(
      id: 'pl-1',
      title: 'Mix',
      description: 'Desc',
      coverUrl: '',
      tracks: [track1, track2],
      createdAt: DateTime.now(),
    );

    expect(playlist.totalDuration.inSeconds, equals(300));
  });

  test('Track model handles offline download fields correctly', () {
    const track = Track(
      id: 'trk-offline',
      title: 'Offline Song',
      artist: 'Artist',
      album: 'Album',
      duration: Duration(seconds: 150),
      coverUrl: '',
      localFilePath: '/path/to/downloaded.mp3',
      isDownloaded: true,
    );

    final json = track.toJson();
    final restored = Track.fromJson(json);

    expect(restored.isDownloaded, isTrue);
    expect(restored.localFilePath, equals('/path/to/downloaded.mp3'));
  });

  testWidgets('SpotiClone boots up in ProviderScope and renders header', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: SpotiCloneApp(),
      ),
    );

    await tester.pump();
    expect(find.text('SpotiClone'), findsOneWidget);
  });

  testWidgets('LibraryScreen renders pinned cards and opens Liked Songs on tap', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: LibraryScreen()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Your Library'), findsOneWidget);
    expect(find.text('Liked Songs'), findsOneWidget);
    expect(find.text('Downloaded'), findsOneWidget);

    await tester.tap(find.text('Liked Songs'));
    await tester.pump();

    final navState = container.read(navigationProvider);
    expect(navState.selectedPlaylist?.id, equals('pl-liked'));
  });

  test('LibraryNotifier create/add/remove playlist tracks persist cleanly on disk', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = Directory.systemTemp.createTempSync('spoticlone_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => tempDir.path,
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(libraryProvider.notifier);
    while (container.read(libraryProvider).isLoading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await notifier.createPlaylist('Test Mix', 'Test Description');

    final created = container.read(libraryProvider).playlists.last;
    expect(created.title, equals('Test Mix'));
    expect(created.tracks, isEmpty);

    const sampleTrack = Track(
      id: 'trk-verify-1',
      title: 'Verify Track',
      artist: 'Verify Artist',
      album: 'Verify Album',
      duration: Duration(seconds: 200),
      coverUrl: '',
    );

    await notifier.addTrackToPlaylist(created.id, sampleTrack);
    expect(
      container.read(libraryProvider).playlists.firstWhere((p) => p.id == created.id).tracks.length,
      equals(1),
    );

    // Adding the same track again should be a no-op
    await notifier.addTrackToPlaylist(created.id, sampleTrack);
    expect(
      container.read(libraryProvider).playlists.firstWhere((p) => p.id == created.id).tracks.length,
      equals(1),
    );

    await notifier.removeTrackFromPlaylist(created.id, sampleTrack.id);
    expect(
      container.read(libraryProvider).playlists.firstWhere((p) => p.id == created.id).tracks,
      isEmpty,
    );

    // Verify atomic persistence wrote valid JSON without leaving .tmp behind
    expect(File('${tempDir.path}/spoticlone_data.json').existsSync(), isTrue);
    expect(File('${tempDir.path}/spoticlone_data.json.tmp').existsSync(), isFalse);
  });
}
