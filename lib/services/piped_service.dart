import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../models/album.dart';
import '../models/artist.dart';
import '../models/playlist.dart';
import '../utils/helper.dart';

class PipedServices extends GetxService {
  final Map<String, dynamic> _headers = {};
  final _dio = Dio();
  String _insApiUrl = "";
  bool _isLoggedIn = false;

  PipedServices() {
    final appPrefsBox = Hive.box('AppPrefs');
    final piped = appPrefsBox.get('piped') ??
        {"isLoggedIn": false, "token": "", "instApiUrl": ""};
    _isLoggedIn = piped["isLoggedIn"];
    if (isLoggedIn) {
      _headers["Authorization"] = piped['token'];
      _insApiUrl = piped["instApiUrl"];
    }
  }

  bool get isLoggedIn => _isLoggedIn;

  Future<Res> login(String insApiUrl, String userName, String password) async {
    final url = "$insApiUrl/login";
    try {
      final response = await _dio
          .post(url, data: {"username": userName, "password": password});
      final data = response.data;
      final appPrefsBox = Hive.box('AppPrefs');
      appPrefsBox.put("piped", {
        "isLoggedIn": true,
        "token": data['token'],
        "instApiUrl": insApiUrl
      });
      _headers["Authorization"] = data['token'];
      _isLoggedIn = true;
      _insApiUrl = insApiUrl;

      if (response.data is Map<String, dynamic> &&
          response.data.containsKey("error")) {
        return Res(0, errorMessage: response.data['error']);
      }

      printINFO("Login successful! token : ${data['token']}");
      return Res(1, response: response.data);
    } on DioException catch (e) {
      printERROR("Login Failed! => ${e.response?.statusMessage ?? e.message}");
      return Res(0, errorMessage: e.response?.statusMessage ?? e.message);
    }
  }

  void logout() {
    final appPrefsBox = Hive.box('AppPrefs');
    appPrefsBox
        .put("piped", {"isLoggedIn": false, "token": "", "instApiUrl": ""});
    _headers["Authorization"] = "";
    _isLoggedIn = false;
    _insApiUrl = "";
  }

  Future<Res> _sendRequest(String endpoint,
      {dynamic data,
      String reqType = "post",
      bool isInstanceListReq = false,
      bool isSongListReq = false}) async {
    final url = isInstanceListReq
        ? "https://piped-instances.kavin.rocks/"
        : "$_insApiUrl$endpoint";
    try {
      final response = reqType == "post"
          ? await _dio.post(
              url,
              data: data,
              options: Options(
                headers: _headers,
              ),
            )
          : await _dio.get(
              url,
              options: (isInstanceListReq || isSongListReq)
                  ? null
                  : Options(
                      headers: _headers,
                    ),
            );

      printINFO("Successful=> $endpoint");

      if (isInstanceListReq) {
        return Res(1,
            response: response.data
                .map((data) =>
                    PipedInstance(name: data['name'], apiUrl: data['api_url']))
                .toList());
      } else {
        if (response.data is Map<String, dynamic> &&
            response.data.containsKey("error")) {
          return Res(0, errorMessage: response.data['error']);
        }
        return Res(1, response: response.data);
      }
    } on DioException catch (e) {
      printERROR("Error ! => ${e.response?.statusMessage ?? e.message}");
      return Res(0, errorMessage: e.response?.statusMessage ?? e.message);
    }
  }

  Future<Res> getAllInstanceList() async {
    return await _sendRequest("", isInstanceListReq: true, reqType: "get");
  }

  Future<Res> createPlaylist(String playlistName) async {
    return await _sendRequest("/user/playlists/create",
        data: {"name": playlistName});
  }

  Future<Res> getAllPlaylists() async {
    return await _sendRequest("/user/playlists", reqType: "get");
  }

  Future<Res> renamePlaylist(String playlistId, String newName) async {
    return await _sendRequest("/user/playlists/rename",
        data: {"playlistId": playlistId, "newName": newName});
  }

  Future<Res> deletePlaylist(String playlistId) async {
    return await _sendRequest("/user/playlists/delete",
        data: {"playlistId": playlistId});
  }

  Future<Res> addToPlaylist(String playlistId, List<String> videosId) async {
    return await _sendRequest("/user/playlists/add",
        data: {"playlistId": playlistId, "videoIds": videosId});
  }

  Future<Res> removeFromPlaylist(String playlistId, int index) async {
    return await _sendRequest("/user/playlists/remove",
        data: {"playlistId": playlistId, "index": index});
  }

  /// Search using Piped API
  /// Returns a map with keys: 'songs', 'videos', 'albums', 'artists', 'playlists'
  /// Each value is a list of parsed items
  Future<Map<String, dynamic>> search(String query,
      {String filter = 'all', int limit = 30}) async {
    const pipedApi = 'https://pipedapi.kavin.rocks';
    final Map<String, dynamic> results = {
      'songs': <dynamic>[],
      'videos': <dynamic>[],
      'albums': <dynamic>[],
      'artists': <dynamic>[],
      'playlists': <dynamic>[],
    };

    try {
      final response = await _dio.get(
        '$pipedApi/search',
        queryParameters: {'q': query, 'filter': filter},
        options: Options(headers: _headers),
      );

      if (response.statusCode != 200 || response.data is! Map) {
        return results;
      }

      final data = response.data as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>?;
      if (items == null || items.isEmpty) return results;

      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final type = item['type'] as String? ?? '';

        if (results.length >= limit) break;

        if (type == 'music_song') {
          final videoId = _extractVideoId(item['url'] as String? ?? '');
          if (videoId.isEmpty) continue;
          final mediaItem = MediaItem(
            id: videoId,
            title: item['title'] as String? ?? '',
            artist: item['uploaderName'] as String? ?? '',
            duration: Duration(
                seconds: (item['duration'] as num?)?.toInt() ?? 0),
            artUri: Uri.tryParse(item['thumbnail'] as String? ?? ''),
            extras: {
              'artists': [
                {'name': item['uploaderName'] as String? ?? ''}
              ],
              'duration_seconds': (item['duration'] as num?)?.toInt() ?? 0,
            },
          );
          results['songs'].add(mediaItem);
        } else if (type == 'video') {
          final videoId = _extractVideoId(item['url'] as String? ?? '');
          if (videoId.isEmpty) continue;
          final mediaItem = MediaItem(
            id: videoId,
            title: item['title'] as String? ?? '',
            artist: item['uploaderName'] as String? ?? '',
            duration: Duration(
                seconds: (item['duration'] as num?)?.toInt() ?? 0),
            artUri: Uri.tryParse(item['thumbnail'] as String? ?? ''),
            extras: {
              'artists': [
                {'name': item['uploaderName'] as String? ?? ''}
              ],
              'duration_seconds': (item['duration'] as num?)?.toInt() ?? 0,
            },
          );
          results['videos'].add(mediaItem);
        } else if (type == 'album') {
          final playlistId =
              _extractPlaylistId(item['url'] as String? ?? '');
          if (playlistId.isEmpty) continue;
          try {
            final album = Album.fromJson({
              'title': item['title'] as String? ?? '',
              'browseId': playlistId,
              'audioPlaylistId': playlistId,
              'artists': [
                {'name': item['uploaderName'] as String? ?? ''}
              ],
              'thumbnails': [
                {'url': item['thumbnail'] as String? ?? ''}
              ],
              'year': null,
              'description': 'Album',
            });
            results['albums'].add(album);
          } catch (_) {
            // Skip malformed album results
          }
        } else if (type == 'channel') {
          final channelUrl =
              item['url'] as String? ?? '';
          final channelId = channelUrl.split('/').last;
          if (channelId.isEmpty) continue;
          try {
            final artist = Artist.fromJson({
              'artist': item['title'] as String? ?? '',
              'browseId': channelId,
              'thumbnails': [
                {'url': item['thumbnail'] as String? ?? ''}
              ],
              'subscribers': item['uploaderName'] as String? ?? '',
            });
            results['artists'].add(artist);
          } catch (_) {
            // Skip malformed artist results
          }
        } else if (type == 'playlist') {
          final playlistId =
              _extractPlaylistId(item['url'] as String? ?? '');
          if (playlistId.isEmpty) continue;
          try {
            final playlist = Playlist.fromJson({
              'title': item['title'] as String? ?? '',
              'playlistId': playlistId,
              'browseId': playlistId,
              'thumbnails': [
                {'url': item['thumbnail'] as String? ?? ''}
              ],
              'description': 'Playlist',
              'itemCount': null,
              'isPipedPlaylist': true,
              'isCloudPlaylist': false,
            });
            results['playlists'].add(playlist);
          } catch (_) {
            // Skip malformed playlist results
          }
        }
      }
    } catch (e) {
      printERROR('Piped search failed: $e');
    }

    return results;
  }

  String _extractVideoId(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      return uri.queryParameters['v'] ?? '';
    }
    // Handle /watch?v=VIDEO_ID or just VIDEO_ID
    if (url.startsWith('/watch')) {
      final params = Uri.tryParse('https://example.com$url');
      return params?.queryParameters['v'] ?? '';
    }
    return url;
  }

  String _extractPlaylistId(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      return uri.queryParameters['list'] ?? '';
    }
    // Handle /playlist?list=PLAYLIST_ID
    if (url.contains('list=')) {
      return url.split('list=').last.split('&').first;
    }
    return url;
  }

  Future<List<MediaItem>> getPlaylistSongs(String playlistid) async {
    final res = await _sendRequest("/playlists/$playlistid",
        reqType: "get", isSongListReq: true);
    if (res.code == 1) {
      return (res.response['relatedStreams'])
          .map((item) {
            return MediaItem(
                id: (item['url']).split("?v=")[1],
                title: item['title'],
                artist: item['uploaderName'],
                duration: Duration(seconds: item['duration']),
                artUri: Uri.tryParse(
                  item['thumbnail'],
                ),
                extras: {
                  'artists': [
                    {"name": item['uploaderName']}
                  ],
                });
          })
          .whereType<MediaItem>()
          .toList();
    }
    return [];
  }
}

class Res {
  final int code;
  final String? errorMessage;
  final dynamic response;
  Res(this.code, {this.errorMessage, this.response});
}

class PipedInstance {
  final String name;
  final String apiUrl;
  PipedInstance({required this.name, required this.apiUrl});
}
