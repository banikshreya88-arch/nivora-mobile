import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class ApiService {
  String baseUrl;
  ApiService({required this.baseUrl});

  String get cleanBase => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get wsLiveUrl {
    final u = cleanBase.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://');
    return u;
  }

  Future<Map<String, dynamic>> setupUser(String name, String gender) async {
    final res = await http.post(
      Uri.parse('$cleanBase/api/user/setup'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': name, 'character_gender': gender}),
    );
    if (res.statusCode >= 400) {
      throw Exception('Setup failed: ${res.body}');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> sendChat({
    required String userId,
    required String message,
    File? imageFile,
    bool includeTts = true,
  }) async {
    final req = http.MultipartRequest('POST', Uri.parse('$cleanBase/api/chat'));
    req.fields['user_id'] = userId;
    req.fields['message'] = message;
    req.fields['include_tts'] = includeTts.toString();

    if (imageFile != null) {
      req.files.add(await http.MultipartFile.fromPath('image', imageFile.path));
    }

    final streamed = await req.send();
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode >= 400) {
      throw Exception('Chat failed: $body');
    }
    return jsonDecode(body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listMemories(String userId) async {
    final res = await http.get(Uri.parse('$cleanBase/api/memories/$userId'));
    if (res.statusCode >= 400) return [];
    final list = jsonDecode(res.body) as List;
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> deleteMemory(String memoryId) async {
    await http.delete(Uri.parse('$cleanBase/api/memories/$memoryId'));
  }

  WebSocketChannel connectLiveSocket(String userId) {
    return WebSocketChannel.connect(Uri.parse('$wsLiveUrl/ws/live?user_id=$userId'));
  }
}
