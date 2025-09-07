
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gemini ESP Controller',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        brightness: Brightness.dark,
      ),
      home: const IpInputScreen(),
    );
  }
}

// IP 주소 입력 화면 (변경 없음)
class IpInputScreen extends StatefulWidget {
  const IpInputScreen({super.key});

  @override
  State<IpInputScreen> createState() => _IpInputScreenState();
}

class _IpInputScreenState extends State<IpInputScreen> {
  final TextEditingController _ipController = TextEditingController();

  @override
  void dispose() {
    _ipController.dispose();
    super.dispose();
  }

  void _connect() {
    if (_ipController.text.isNotEmpty) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ControlScreen(ipAddress: _ipController.text),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('IP 주소를 입력해주세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ESP32-CAM 연결'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              TextField(
                controller: _ipController,
                decoration: const InputDecoration(
                  labelText: 'ESP32 IP 주소',
                  hintText: '예: 192.168.50.133',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: _connect,
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 50, vertical: 15),
                  textStyle: const TextStyle(fontSize: 18),
                ),
                child: const Text('연결'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- 최종 수정된 조종 및 비디오 스트리밍 화면 ---
class ControlScreen extends StatefulWidget {
  final String ipAddress;
  const ControlScreen({super.key, required this.ipAddress});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  final _streamController = StreamController<Uint8List>.broadcast();
  final _frameBuffer = BytesBuilder();
  HttpClient? _httpClient;
  StreamSubscription? _subscription;
  bool isLedOn = false;

  @override
  void initState() {
    super.initState();
    _startStreaming();
  }

  @override
  void dispose() {
    _stopStreaming();
    _streamController.close();
    super.dispose();
  }

  Future<void> _startStreaming() async {
    try {
      _httpClient = HttpClient();
      final url = Uri.parse('http://${widget.ipAddress}:81/stream');
      final request = await _httpClient!.getUrl(url);
      final response = await request.close();

      _subscription = response.listen(
        (List<int> chunk) {
          _frameBuffer.add(chunk);
          _processBuffer();
        },
        onDone: () {
          print("Stream Done");
          _stopStreaming();
        },
        onError: (error) {
          print("Stream Error: $error");
          _stopStreaming();
        },
        cancelOnError: true,
      );
    } catch (e) {
      print("Connection Error: $e");
      _stopStreaming();
    }
  }

  void _processBuffer() {
    // 버퍼에 데이터가 충분히 쌓일 때까지 계속 시도
    while (true) {
      final buffer = _frameBuffer.toBytes();
      int startIndex = -1;
      int endIndex = -1;

      // JPEG 시작 마커(0xFFD8) 찾기
      for (int i = 0; i < buffer.length - 1; i++) {
        if (buffer[i] == 0xFF && buffer[i + 1] == 0xD8) {
          startIndex = i;
          break;
        }
      }

      if (startIndex == -1) {
        // 시작 마커가 없으면 더 이상 처리할 프레임이 없음
        break;
      }

      // 시작 마커 이후에 JPEG 끝 마커(0xFFD9) 찾기
      for (int i = startIndex + 2; i < buffer.length - 1; i++) {
        if (buffer[i] == 0xFF && buffer[i + 1] == 0xD9) {
          endIndex = i + 1;
          break;
        }
      }

      if (endIndex == -1) {
        // 끝 마커가 없으면 프레임이 아직 완성되지 않음
        break;
      }

      // 완전한 프레임 데이터 추출 및 스트림에 추가
      final frameData = buffer.sublist(startIndex, endIndex + 1);
      _streamController.add(Uint8List.fromList(frameData));

      // 처리된 부분을 버퍼에서 제거
      final remaining = buffer.sublist(endIndex + 1);
      _frameBuffer.clear();
      _frameBuffer.add(remaining);
    }
  }

  void _stopStreaming() {
    _subscription?.cancel();
    _httpClient?.close(force: true);
    _httpClient = null;
    _subscription = null;
  }

  Future<void> _sendCommand(String command) async {
    try {
      await http.get(Uri.parse('http://${widget.ipAddress}/action?go=$command'));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('명령 전송 실패: $e')),
        );
      }
    }
  }

  void _toggleLed() {
    setState(() {
      isLedOn = !isLedOn;
    });
    _sendCommand(isLedOn ? 'led_on' : 'led_off');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('조종 화면: ${widget.ipAddress}'),
      ),
      body: Stack(
        children: [
          Center(
            child: StreamBuilder<Uint8List>(
              stream: _streamController.stream,
              builder: (context, snapshot) {
                if (snapshot.hasData) {
                  return Image.memory(
                    snapshot.data!,
                    gaplessPlayback: true,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.cover,
                  );
                } else if (snapshot.hasError) {
                  return Center(
                    child: Text('스트림 오류: ${snapshot.error}'),
                  );
                } else {
                  return const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 20),
                        Text('스트림 수신 대기 중...'),
                      ],
                    ),
                  );
                }
              },
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              padding: const EdgeInsets.all(20.0),
              color: Colors.black.withOpacity(0.5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      const SizedBox(width: 60),
                      ControlButton(
                        icon: Icons.arrow_upward,
                        command: 'forward',
                        onCommand: _sendCommand,
                      ),
                      ControlButton(
                        icon: isLedOn ? Icons.lightbulb : Icons.lightbulb_outline,
                        onPress: _toggleLed,
                        color: isLedOn ? Colors.yellow : Colors.white,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      ControlButton(
                        icon: Icons.arrow_back,
                        command: 'left',
                        onCommand: _sendCommand,
                      ),
                      ControlButton(
                        icon: Icons.stop_circle_outlined,
                        command: 'stop',
                        onCommand: _sendCommand,
                      ),
                      ControlButton(
                        icon: Icons.arrow_forward,
                        command: 'right',
                        onCommand: _sendCommand,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                       ControlButton(
                        icon: Icons.remove,
                        command: 'minus',
                        onCommand: _sendCommand,
                      ),
                      ControlButton(
                        icon: Icons.arrow_downward,
                        command: 'backward',
                        onCommand: _sendCommand,
                      ),
                       ControlButton(
                        icon: Icons.add,
                        command: 'plus',
                        onCommand: _sendCommand,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 조종 버튼 위젯 (변경 없음)
class ControlButton extends StatelessWidget {
  final IconData icon;
  final String? command;
  final Function(String)? onCommand;
  final VoidCallback? onPress;
  final Color? color;

  const ControlButton({
    super.key,
    required this.icon,
    this.command,
    this.onCommand,
    this.onPress,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        if (onPress != null) {
          onPress!();
        }
        if (command != null && onCommand != null) {
          if (!['forward', 'backward', 'left', 'right'].contains(command)) {
            onCommand!(command!);
          }
        }
      },
      onLongPressStart: (_) {
        if (command != null && onCommand != null) {
          if (['forward', 'backward', 'left', 'right'].contains(command)) {
            onCommand!(command!);
          }
        }
      },
      onLongPressEnd: (_) {
        if (command != null && onCommand != null) {
          if (['forward', 'backward', 'left', 'right'].contains(command)) {
            onCommand!('stop');
          }
        }
      },
      child: CircleAvatar(
        radius: 30,
        backgroundColor: Colors.white.withOpacity(0.7),
        child: Icon(icon, size: 30, color: color ?? Colors.black),
      ),
    );
  }
}
