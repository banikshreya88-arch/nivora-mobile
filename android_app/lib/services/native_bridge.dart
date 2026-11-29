import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';

class NativeBridge {
  static const MethodChannel _method = MethodChannel('com.nivora.assistant/native');
  static const EventChannel _events = EventChannel('com.nivora.assistant/events');

  static Stream<Map<dynamic, dynamic>>? _eventStream;

  static Stream<Map<dynamic, dynamic>> get events {
    _eventStream ??= _events.receiveBroadcastStream().map((e) => Map<dynamic, dynamic>.from(e as Map));
    return _eventStream!;
  }

  static Future<Map<String, dynamic>> getDeviceInfo() async {
    final res = await _method.invokeMethod('getDeviceInfo');
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, String>>> searchContacts(String query) async {
    final res = await _method.invokeMethod('searchContacts', {'query': query});
    return (res as List).map((e) => Map<String, String>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> makeCall({String phoneNumber = '', String contactName = ''}) async {
    final res = await _method.invokeMethod('makeCall', {
      'phone_number': phoneNumber,
      'contact_name': contactName,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> sendWhatsApp({
    String phoneNumber = '',
    String contactName = '',
    required String message,
  }) async {
    final res = await _method.invokeMethod('sendWhatsApp', {
      'phone_number': phoneNumber,
      'contact_name': contactName,
      'message': message,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> openApp(String appName) async {
    final res = await _method.invokeMethod('openApp', {'app_name': appName});
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, String>>> readNotifications() async {
    final res = await _method.invokeMethod('readNotifications');
    return (res as List).map((e) => Map<String, String>.from(e as Map)).toList();
  }

  static Future<void> openNotificationSettings() async {
    await _method.invokeMethod('openNotificationSettings');
  }

  static Future<Map<String, dynamic>> setReminder(String title, {int hour = 9, int minute = 0}) async {
    final res = await _method.invokeMethod('setReminder', {
      'title': title,
      'hour': hour,
      'minute': minute,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> startLiveAudio() async => _method.invokeMethod('startLiveAudio');
  static Future<void> stopLiveAudio() async => _method.invokeMethod('stopLiveAudio');
  static Future<void> playPcm24k(Uint8List bytes) async => _method.invokeMethod('playPcm24k', {'bytes': bytes});
  static Future<void> stopPcmPlayback() async => _method.invokeMethod('stopPcmPlayback');

  static Future<void> startWakeWordService() async => _method.invokeMethod('startWakeWordService');
  static Future<void> stopWakeWordService() async => _method.invokeMethod('stopWakeWordService');
}
