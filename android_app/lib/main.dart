import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'services/api_service.dart';
import 'services/native_bridge.dart';
import 'widgets/blackboard_overlay.dart';
import 'widgets/character_stage.dart';

void main() {
  runApp(const NivoraApp());
}

class NivoraApp extends StatelessWidget {
  const NivoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NIVORA',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF040714),
        colorScheme: const ColorScheme.dark(primary: Color(0xFF3B82F6)),
      ),
      home: const NivoraHome(),
    );
  }
}

class NivoraHome extends StatefulWidget {
  const NivoraHome({super.key});

  @override
  State<NivoraHome> createState() => _NivoraHomeState();
}

class _NivoraHomeState extends State<NivoraHome> {
  String _backendUrl = 'https://your-nivora-backend.onrender.com';
  String? _userId;
  String _userName = '';
  String _gender = 'girl';
  bool _loading = true;

  bool _liveActive = false;
  bool _muted = false;
  bool _wakeWordEnabled = false;
  double _voiceLevel = 0.0;
  String _statusText = 'Tap Orb to Talk';

  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;
  StreamSubscription? _nativeSub;

  File? _phoneImage;
  bool _inspectMode = false;
  Timer? _phoneTimer;

  Map<String, dynamic>? _blackboard;
  final List<Map<String, String>> _chatMessages = [];
  final TextEditingController _textCtrl = TextEditingController();
  final AudioPlayer _audioPlayer = AudioPlayer();

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _listenNativeEvents();
  }

  @override
  void dispose() {
    _stopLiveVoice();
    _nativeSub?.cancel();
    _phoneTimer?.cancel();
    _audioPlayer.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _backendUrl = prefs.getString('backend_url') ?? _backendUrl;
      _userId = prefs.getString('user_id');
      _userName = prefs.getString('user_name') ?? '';
      _gender = prefs.getString('gender') ?? 'girl';
      _wakeWordEnabled = prefs.getBool('wake_word') ?? false;
      _loading = false;
    });
  }

  void _listenNativeEvents() {
    _nativeSub = NativeBridge.events.listen((ev) {
      final type = ev['type'];
      if (type == 'mic_pcm' && _liveActive && !_muted && _ws != null) {
        final bytes = ev['bytes'] as Uint8List;
        _ws!.sink.add(jsonEncode({
          'realtimeInput': {
            'audio': {
              'data': base64Encode(bytes),
              'mimeType': 'audio/pcm;rate=16000',
            }
          }
        }));
      } else if (type == 'wake_word') {
        if (!_liveActive) _startLiveVoice();
      } else if (type == 'incoming_call') {
        final caller = ev['name'] ?? ev['number'] ?? 'Unknown';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('📞 Incoming call from $caller')),
          );
        }
        if (_liveActive && _ws != null) {
          _ws!.sink.add(jsonEncode({
            'realtimeInput': {
              'text': 'Incoming phone call from $caller. Announce who is calling me briefly.'
            }
          }));
        }
      }
    });
  }

  Future<void> _requestAssistantPermissions() async {
    await [
      Permission.microphone,
      Permission.contacts,
      Permission.phone,
      Permission.notification,
    ].request();
  }

  Future<void> _startLiveVoice() async {
    if (_userId == null) return;
    await _requestAssistantPermissions();

    final api = ApiService(baseUrl: _backendUrl);
    try {
      _ws = api.connectLiveSocket(_userId!);
      setState(() {
        _liveActive = true;
        _statusText = 'Connecting...';
      });

      _wsSub = _ws!.stream.listen(
        (raw) async {
          final msg = jsonDecode(raw.toString()) as Map<String, dynamic>;
          if (msg.containsKey('setupComplete')) {
            setState(() => _statusText = 'Listening...');
            await NativeBridge.startLiveAudio();
            return;
          }

          if (msg.containsKey('serverContent')) {
            final sc = msg['serverContent'] as Map<String, dynamic>;
            if (sc['interrupted'] == true) {
              await NativeBridge.stopPcmPlayback();
              setState(() => _voiceLevel = 0);
            }
            final parts = sc['modelTurn']?['parts'] as List?;
            if (parts != null) {
              for (final p in parts) {
                final b64 = p['inlineData']?['data'] as String?;
                if (b64 != null && !_muted) {
                  final pcm = base64Decode(b64);
                  setState(() {
                    _voiceLevel = 0.7;
                    _statusText = 'NIVORA Speaking...';
                  });
                  await NativeBridge.playPcm24k(pcm);
                }
              }
            }
            if (sc['turnComplete'] == true && mounted) {
              setState(() {
                _voiceLevel = 0.0;
                _statusText = 'Listening...';
              });
            }
          }

          if (msg.containsKey('toolCall')) {
            await _handleLiveToolCalls(msg['toolCall'] as Map<String, dynamic>);
          }
        },
        onError: (_) => _stopLiveVoice(),
        onDone: () => _stopLiveVoice(),
      );
    } catch (e) {
      setState(() {
        _liveActive = false;
        _statusText = 'Connection Error';
      });
    }
  }

  Future<void> _handleLiveToolCalls(Map<String, dynamic> toolCall) async {
    final calls = (toolCall['functionCalls'] as List?) ?? [];
    final responses = <Map<String, dynamic>>[];

    for (final fc in calls) {
      final name = fc['name'] as String;
      final id = fc['id'] as String;
      final args = Map<String, dynamic>.from((fc['args'] as Map?) ?? {});
      dynamic res = {'ok': true};

      if (name == 'show_blackboard') {
        setState(() => _blackboard = args);
      } else if (name == 'hold_photo_6s') {
        _resetPhoneHideTimer(seconds: 6);
      } else if (name == 'search_contacts') {
        res = await NativeBridge.searchContacts((args['query'] ?? '').toString());
      } else if (name == 'make_call') {
        res = await NativeBridge.makeCall(
          phoneNumber: (args['phone_number'] ?? '').toString(),
          contactName: (args['contact_name'] ?? '').toString(),
        );
      } else if (name == 'send_whatsapp') {
        res = await NativeBridge.sendWhatsApp(
          phoneNumber: (args['phone_number'] ?? '').toString(),
          contactName: (args['contact_name'] ?? '').toString(),
          message: (args['message'] ?? '').toString(),
        );
      } else if (name == 'open_app') {
        res = await NativeBridge.openApp((args['app_name'] ?? '').toString());
      } else if (name == 'read_notifications') {
        res = await NativeBridge.readNotifications();
      } else if (name == 'set_reminder') {
        res = await NativeBridge.setReminder(
          (args['title'] ?? 'Reminder').toString(),
          hour: (args['hour'] as int?) ?? 9,
          minute: (args['minute'] as int?) ?? 0,
        );
      } else if (name == 'get_device_info') {
        res = await NativeBridge.getDeviceInfo();
      }

      responses.add({
        'name': name,
        'id': id,
        'response': {'result': res},
      });
    }

    if (responses.isNotEmpty && _ws != null) {
      _ws!.sink.add(jsonEncode({
        'toolResponse': {'functionResponses': responses}
      }));
    }
  }

  Future<void> _stopLiveVoice() async {
    await NativeBridge.stopLiveAudio();
    await NativeBridge.stopPcmPlayback();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = null;
    if (mounted) {
      setState(() {
        _liveActive = false;
        _voiceLevel = 0;
        _statusText = 'Tap Orb to Talk';
      });
    }
  }

  void _resetPhoneHideTimer({int seconds = 2}) {
    _phoneTimer?.cancel();
    _phoneTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) {
        setState(() {
          _inspectMode = false;
          _phoneImage = null;
        });
      }
    });
  }

  Future<void> _pickAndSendPhoto() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (xfile == null) return;

    final file = File(xfile.path);
    setState(() {
      _phoneImage = file;
      _inspectMode = true;
    });
    _resetPhoneHideTimer(seconds: 2);

    if (_liveActive && _ws != null) {
      final b64 = base64Encode(await file.readAsBytes());
      _ws!.sink.add(jsonEncode({
        'realtimeInput': {
          'video': {'data': b64, 'mimeType': 'image/jpeg'}
        }
      }));
      _ws!.sink.add(jsonEncode({
        'realtimeInput': {
          'text': "I just sent you a photo. First say 'দেখছি...' (or equivalent in our current language), inspect every detail, call hold_photo_6s if it has lots of details, and explain what you see."
        }
      }));
    } else if (_userId != null) {
      final api = ApiService(baseUrl: _backendUrl);
      final res = await api.sendChat(userId: _userId!, message: '', imageFile: file, includeTts: !_muted);
      setState(() {
        _chatMessages.add({'role': 'assistant', 'text': (res['reply'] ?? '').toString()});
      });
    }
  }

  void _openTextChatSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0B1126),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 12,
            left: 14,
            right: 14,
            top: 14,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.62,
            child: Column(
              children: [
                const Text('NIVORA Text Chat', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    itemCount: _chatMessages.length,
                    itemBuilder: (_, i) {
                      final m = _chatMessages[i];
                      final isUser = m['role'] == 'user';
                      return Align(
                        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isUser ? const Color(0xFF1D4ED8) : const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(m['text'] ?? ''),
                        ),
                      );
                    },
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textCtrl,
                        decoration: const InputDecoration(hintText: 'Type message...'),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.send, color: Color(0xFF60A5FA)),
                      onPressed: () async {
                        final txt = _textCtrl.text.trim();
                        if (txt.isEmpty || _userId == null) return;
                        _textCtrl.clear();
                        setSheetState(() => _chatMessages.add({'role': 'user', 'text': txt}));
                        final api = ApiService(baseUrl: _backendUrl);
                        final res = await api.sendChat(userId: _userId!, message: txt, includeTts: !_muted);
                        if (res['blackboard'] != null) {
                          setState(() => _blackboard = Map<String, dynamic>.from(res['blackboard']));
                        }
                        setSheetState(() => _chatMessages.add({'role': 'assistant', 'text': (res['reply'] ?? '').toString()}));
                        if (res['audio_base64'] != null && !_muted) {
                          await _audioPlayer.play(BytesSource(base64Decode(res['audio_base64'])));
                        }
                      },
                    ),
                  ],
                )
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_userId == null) {
      return _buildWelcomeScreen();
    }

    return GestureDetector(
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -300 && !_liveActive) {
          _startLiveVoice();
        }
      },
      child: Scaffold(
        drawer: _buildDrawer(),
        body: Stack(
          children: [
            CharacterStage(
              gender: _gender,
              voiceLevel: _voiceLevel,
              phoneImage: _phoneImage,
              inspectMode: _inspectMode,
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Builder(
                      builder: (ctx) => IconButton(
                        icon: const Icon(Icons.menu, color: Colors.white),
                        onPressed: () => Scaffold.of(ctx).openDrawer(),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chat_bubble_outline, color: Colors.white),
                      onPressed: _openTextChatSheet,
                    ),
                  ],
                ),
              ),
            ),
            if (_blackboard != null)
              BlackboardOverlay(
                data: _blackboard!,
                onClose: () => setState(() => _blackboard = null),
              ),
            Positioned(
              bottom: 22,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0x99050A1C),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: _pickAndSendPhoto,
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0F172A),
                            border: Border.all(color: Colors.white38, width: 1.5),
                          ),
                          child: const Icon(Icons.add, size: 32, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 24),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onTap: () => _liveActive ? _stopLiveVoice() : _startLiveVoice(),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 70 + (_voiceLevel * 10),
                              height: 70 + (_voiceLevel * 10),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const RadialGradient(
                                  center: Alignment(-0.3, -0.35),
                                  colors: [Color(0xFFBAE6FD), Color(0xFF3B82F6), Color(0xFF1E3A8A)],
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF3B82F6).withOpacity(_liveActive ? 0.85 : 0.35),
                                    blurRadius: _liveActive ? 34 : 14,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(_statusText, style: const TextStyle(fontSize: 11, color: Color(0xFF93C5FD))),
                        ],
                      ),
                      const SizedBox(width: 24),
                      InkWell(
                        onTap: () {
                          setState(() => _muted = !_muted);
                          if (_muted) NativeBridge.stopPcmPlayback();
                        },
                        child: Container(
                          height: 52,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: _muted ? const Color(0x997F1D1D) : const Color(0xFF0F172A),
                            border: Border.all(color: _muted ? Colors.redAccent : Colors.white38),
                          ),
                          child: Center(
                            child: Text(_muted ? '🔇 Unmute' : '🔊 Mute', style: const TextStyle(fontSize: 13)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWelcomeScreen() {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: _backendUrl);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 16),
              const Text('Welcome to NIVORA', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text('Your AI Companion. Always with you.', style: TextStyle(color: Colors.white60)),
              const SizedBox(height: 20),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Your Name', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(labelText: 'FastAPI Backend URL', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                    label: const Text('Boy'),
                    selected: _gender == 'boy',
                    onSelected: (_) => setState(() => _gender = 'boy'),
                  ),
                  const SizedBox(width: 14),
                  ChoiceChip(
                    label: const Text('Girl'),
                    selected: _gender == 'girl',
                    onSelected: (_) => setState(() => _gender = 'girl'),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              ElevatedButton(
                style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  final api = ApiService(baseUrl: urlCtrl.text.trim());
                  final user = await api.setupUser(nameCtrl.text.trim(), _gender);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('backend_url', urlCtrl.text.trim());
                  await prefs.setString('user_id', user['id'].toString());
                  await prefs.setString('user_name', user['name'].toString());
                  await prefs.setString('gender', _gender);
                  setState(() {
                    _backendUrl = urlCtrl.text.trim();
                    _userId = user['id'].toString();
                    _userName = user['name'].toString();
                  });
                },
                child: const Text('Continue →'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: const Color(0xFF0A1026),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Hi, $_userName!', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const Divider(),
            SwitchListTile(
              title: const Text('Hey NIVORA Wake Word'),
              value: _wakeWordEnabled,
              onChanged: (v) async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('wake_word', v);
                if (v) {
                  await NativeBridge.startWakeWordService();
                } else {
                  await NativeBridge.stopWakeWordService();
                }
                setState(() => _wakeWordEnabled = v);
              },
            ),
            ListTile(
              leading: const Icon(Icons.notifications_active),
              title: const Text('Grant Notification Access'),
              onTap: () => NativeBridge.openNotificationSettings(),
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: Text('Switch to ${_gender == 'boy' ? 'Girl' : 'Boy'}'),
              onTap: () async {
                final next = _gender == 'boy' ? 'girl' : 'boy';
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('gender', next);
                setState(() => _gender = next);
              },
            ),
          ],
        ),
      ),
    );
  }
}
