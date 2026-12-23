import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../../domain/models/playlist.dart';
import '../../domain/models/track.dart';
import '../music_catalog.dart';

class LocalStorageService {
  static const String _storageFileName = 'spoticlone_data.json';
  static const String _credentialsFileName = 'spoticlone_credentials.json';
  static Future<void> _writeLock = Future.value();

  Future<File> _getFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_storageFileName');
  }

  Future<File> _getCredentialsFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$_credentialsFileName');
  }

  Future<void> _withWriteLock(Future<void> Function() action) {
    final next = _writeLock.then((_) => action());
    _writeLock = next.catchError((_) {});
    return next;
  }

  Future<void> _atomicWriteJson(File file, Map<String, dynamic> data) async {
    try {
      await file.parent.create(recursive: true);
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(jsonEncode(data), flush: true);
      await tmpFile.rename(file.path);
    } catch (e, st) {
      debugPrint('[LocalStorageService] Failed to write ${file.path}: $e\n$st');
    }
  }

  Future<Map<String, dynamic>> _readData() async {
    try {
      final file = await _getFile();
      if (!await file.exists()) {
        return {
          'liked_track_ids': <String>[],
          'downloaded_tracks': <String, dynamic>{},
          'downloaded_tracks_metadata': <String, dynamic>{},
          'liked_tracks_metadata': <String, dynamic>{},
          'custom_playlists': <dynamic>[],
          'history_track_ids': <String>[],
        };
      }
      final content = await file.readAsString();
      return jsonDecode(content) as Map<String, dynamic>;
    } catch (e) {
      return {
        'liked_track_ids': <String>[],
        'downloaded_tracks': <String, dynamic>{},
        'downloaded_tracks_metadata': <String, dynamic>{},
        'liked_tracks_metadata': <String, dynamic>{},
        'custom_playlists': <dynamic>[],
        'history_track_ids': <String>[],
      };
    }
  }

  Future<void> _writeData(Map<String, dynamic> data) async {
    final file = await _getFile();
    await _atomicWriteJson(file, data);
  }

  Future<void> _mutateData(void Function(Map<String, dynamic> data) mutator) {
    return _withWriteLock(() async {
      final data = await _readData();
      mutator(data);
      await _writeData(data);
    });
  }

  Future<Set<String>> loadLikedTrackIds() async {
    final data = await _readData();
    final list = data['liked_track_ids'] as List<dynamic>? ?? [];
    return list.map((e) => e.toString()).toSet();
  }

  Future<void> saveLikedTrackIds(Set<String> ids) async {
    await _mutateData((data) {
      data['liked_track_ids'] = ids.toList();
    });
  }

  Future<Map<String, String>> loadDownloadedTrackPaths() async {
    final data = await _readData();
    final map = data['downloaded_tracks'] as Map<String, dynamic>? ?? {};
    return map.map((k, v) => MapEntry(k, v.toString()));
  }

  Future<void> saveDownloadedTrackPath(String trackId, String? localPath) async {
    await _mutateData((data) {
      final map = Map<String, dynamic>.from(data['downloaded_tracks'] as Map<String, dynamic>? ?? {});
      if (localPath == null) {
        map.remove(trackId);
      } else {
        map[trackId] = localPath;
      }
      data['downloaded_tracks'] = map;
    });
  }

  Future<Map<String, Track>> loadDownloadedTracksMetadata() async {
    final data = await _readData();
    final map = data['downloaded_tracks_metadata'] as Map<String, dynamic>? ?? {};
    final result = <String, Track>{};
    for (final entry in map.entries) {
      if (entry.value is Map<String, dynamic>) {
        result[entry.key] = Track.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    return result;
  }

  Future<void> saveDownloadedTrackMetadata(Track track, {bool remove = false}) async {
    await _mutateData((data) {
      final map = Map<String, dynamic>.from(data['downloaded_tracks_metadata'] as Map<String, dynamic>? ?? {});
      if (remove) {
        map.remove(track.id);
      } else {
        map[track.id] = track.toJson();
      }
      data['downloaded_tracks_metadata'] = map;
    });
  }

  Future<Map<String, Track>> loadLikedTracksMetadata() async {
    final data = await _readData();
    final map = data['liked_tracks_metadata'] as Map<String, dynamic>? ?? {};
    final result = <String, Track>{};
    for (final entry in map.entries) {
      if (entry.value is Map<String, dynamic>) {
        result[entry.key] = Track.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    return result;
  }

  Future<void> saveLikedTrackMetadata(Track track, {bool remove = false}) async {
    await _mutateData((data) {
      final map = Map<String, dynamic>.from(data['liked_tracks_metadata'] as Map<String, dynamic>? ?? {});
      if (remove) {
        map.remove(track.id);
      } else {
        map[track.id] = track.toJson();
      }
      data['liked_tracks_metadata'] = map;
    });
  }

  Future<List<Playlist>> loadPlaylists() async {
    final data = await _readData();
    final customList = data['custom_playlists'] as List<dynamic>? ?? [];
    final customPlaylists = customList
        .map((e) => Playlist.fromJson(e as Map<String, dynamic>))
        .toList();

    // Combine initial built-in playlists + custom playlists
    final allPlaylists = <Playlist>[
      ...MusicCatalog.initialPlaylists,
      ...customPlaylists,
    ];
    return allPlaylists;
  }

  Future<void> saveCustomPlaylists(List<Playlist> customPlaylists) async {
    await _mutateData((data) {
      data['custom_playlists'] = customPlaylists.map((p) => p.toJson()).toList();
    });
  }

  Future<Map<String, String>> loadSpotifyCredentials() async {
    try {
      final credFile = await _getCredentialsFile();
      if (await credFile.exists()) {
        final content = await credFile.readAsString();
        final credData = jsonDecode(content) as Map<String, dynamic>;
        return {
          'client_id': (credData['spotify_client_id'] ?? '').toString(),
          'client_secret': (credData['spotify_client_secret'] ?? '').toString(),
        };
      }
    } catch (e) {
      debugPrint('[LocalStorageService] Failed to read credentials file: $e');
    }

    // One-time migration from legacy Documents/spoticlone_data.json
    final legacyData = await _readData();
    final legacyId = (legacyData['spotify_client_id'] ?? '').toString();
    final legacySecret = (legacyData['spotify_client_secret'] ?? '').toString();
    if (legacyId.isNotEmpty || legacySecret.isNotEmpty) {
      await saveSpotifyCredentials(legacyId, legacySecret);
      await _mutateData((data) {
        data.remove('spotify_client_id');
        data.remove('spotify_client_secret');
      });
    }
    return {
      'client_id': legacyId,
      'client_secret': legacySecret,
    };
  }

  Future<void> saveSpotifyCredentials(String clientId, String clientSecret) async {
    await _withWriteLock(() async {
      final credFile = await _getCredentialsFile();
      await _atomicWriteJson(credFile, {
        'spotify_client_id': clientId.trim(),
        'spotify_client_secret': clientSecret.trim(),
      });
    });
  }

  Future<String> exportPlaylistsJson(List<Playlist> playlists) async {
    return const JsonEncoder.withIndent('  ').convert(
      playlists.map((p) => p.toJson()).toList(),
    );
  }

  Future<List<Playlist>> importPlaylistsJson(String jsonString) async {
    final dynamic decoded = jsonDecode(jsonString);

    if (decoded is Map<String, dynamic>) {
      // 1. Wrapped list of playlists: { "playlists": [...] }
      if (decoded['playlists'] is List) {
        final list = decoded['playlists'] as List;
        return list.whereType<Map<String, dynamic>>().map((e) => Playlist.fromJson(e)).toList();
      }

      // 1b. Spotify-like playlists query: { "playlists": { "items": [...] } }
      if (decoded['playlists'] is Map && decoded['playlists']['items'] is List) {
        final list = decoded['playlists']['items'] as List;
        return list.whereType<Map<String, dynamic>>().map((e) => Playlist.fromJson(e)).toList();
      }

      // 2. Object with items: { "items": [...] }
      if (decoded['items'] is List) {
        final items = decoded['items'] as List;
        return importPlaylistsJson(jsonEncode(items));
      }

      // 3. Object with track list: { "tracks": [...] } or { "data": [...] }
      final hasTracksList = (decoded['tracks'] is List) ||
          (decoded['trackList'] is List) ||
          (decoded['songs'] is List) ||
          (decoded['tracks'] is Map && (decoded['tracks']['items'] is List || decoded['tracks']['data'] is List)) ||
          (decoded['data'] is List);

      if (hasTracksList || decoded.containsKey('playlist_id') || decoded.containsKey('playlistId')) {
        return [Playlist.fromJson(decoded)];
      }

      // 4. Single track object (e.g. { "title": "...", "artist": "..." } or { "track": {...} })
      final isSingleTrack = decoded.containsKey('artist') ||
          decoded.containsKey('artists') ||
          decoded.containsKey('artist_name') ||
          decoded.containsKey('artistName') ||
          decoded.containsKey('duration') ||
          decoded.containsKey('duration_ms') ||
          decoded.containsKey('duration_seconds') ||
          (decoded['track'] is Map<String, dynamic>);

      if (isSingleTrack) {
        final trackData = decoded['track'] is Map<String, dynamic>
            ? decoded['track'] as Map<String, dynamic>
            : decoded;
        final track = Track.fromJson(trackData);
        final playlistId = 'pl-import-${track.id}';
        return [
          Playlist(
            id: playlistId,
            title: 'Imported Track',
            description: 'Imported track: ${track.title} by ${track.artist}',
            coverUrl: track.coverUrl,
            tracks: [track],
            isCustom: true,
            createdAt: DateTime.now(),
          ),
        ];
      }

      // Fallback: parse as single playlist
      if (decoded.containsKey('title') || decoded.containsKey('name')) {
        return [Playlist.fromJson(decoded)];
      }
    }

    if (decoded is List) {
      if (decoded.isEmpty) return [];

      final first = decoded.first;
      // If items look like playlists (contain 'tracks' or 'trackList' or 'playlist_id')
      if (first is Map<String, dynamic> &&
          (first.containsKey('tracks') || first.containsKey('trackList') || first.containsKey('playlist_id'))) {
        return decoded.whereType<Map<String, dynamic>>().map((e) => Playlist.fromJson(e)).toList();
      }

      // Otherwise, items are a list of tracks: [ { "title": "...", "artist": "..." }, ... ]
      // Auto-wrap into an "Imported Playlist"
      final tracks = decoded
          .whereType<Map<String, dynamic>>()
          .map((e) {
            final trackData = e.containsKey('track') && e['track'] is Map<String, dynamic>
                ? e['track'] as Map<String, dynamic>
                : e;
            return Track.fromJson(trackData);
          })
          .toList();

      final firstTrackId = tracks.isNotEmpty ? tracks.first.id : 'empty';
      final trackHash = tracks.fold<int>(0, (prev, t) => (prev ^ t.id.hashCode).abs());
      final deterministicId = 'pl-json-$firstTrackId-$trackHash';

      return [
        Playlist(
          id: deterministicId,
          title: 'Imported Playlist',
          description: 'Imported from JSON (${tracks.length} tracks)',
          coverUrl: tracks.isNotEmpty
              ? tracks.first.coverUrl
              : Track.defaultCoverUrl,
          tracks: tracks,
          isCustom: true,
          createdAt: DateTime.now(),
        ),
      ];
    }

    return [];
  }
}
