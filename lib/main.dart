import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

/// Supabase 프로젝트 REST/Realtime 엔드포인트 URL
const _supabaseUrl = 'https://xukyxquvqdlgvrenhkyz.supabase.co';

/// Supabase anon(익명) 공개 키 — 클라이언트 앱에서 DB 접근 시 사용
const _supabaseAnonKey = 'sb_publishable_bRpLUXXmBaD4Ib8BnD54Ew_noZq8scB';

/// 앱 진입점.
///
/// 1. Flutter 엔진 바인딩 초기화
/// 2. Supabase 클라이언트 초기화 (이후 [SupabaseService]에서 사용)
/// 3. [MyApp] 실행
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: _supabaseUrl,
    anonKey: _supabaseAnonKey,
  );
  runApp(const MyApp());
}

/// 앱 루트 위젯 — [MaterialApp]과 최초 화면([HomeScreen])을 설정합니다.
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '잘지내 MVP',
      home: const HomeScreen(),
    );
  }
}

/// 마지막 안부 확인 시각을 사용자 친화적인 상대 시간 문구로 변환합니다.
///
/// [lastActive]: DB에서 받은 `last_active_time` (null이면 아직 기록 없음)
///
/// 반환 예: "방금 전", "5분 전", "2시간 전", "3일 전"
///
/// [Timer.periodic]으로 1초마다 [setState]를 호출해
/// "방금 전" → "1분 전"처럼 시간 경과에 따라 문구가 자연스럽게 바뀝니다.
String formatRelativeTime(DateTime? lastActive) {
  if (lastActive == null) return '아직 기록 없음';

  /// 현재 기기 시각과 마지막 활동 시각의 차이 (로컬 시간 기준)
  final diff = DateTime.now().difference(lastActive.toLocal());

  if (diff.inSeconds < 60) return '방금 전';
  if (diff.inMinutes < 60) return '${diff.inMinutes}분 전';
  if (diff.inHours < 24) return '${diff.inHours}시간 전';
  return '${diff.inDays}일 전';
}

/// Supabase에서 내려온 `last_active_time` 원시값을 [DateTime]으로 파싱합니다.
///
/// [raw]: JSON에서 온 값 — [String] (ISO 8601) 또는 [DateTime]일 수 있음
///
/// 파싱 실패 시 `null` 반환
DateTime? parseLastActive(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw);
  return null;
}

/// 역할 선택 진입 화면 — 자녀/부모 중 하나를 선택해 각 화면으로 이동합니다.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            /// 자녀 역할 선택 → [ChildScreen]으로 이동
            ElevatedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const ChildScreen()),
                );
              },
              child: const Text('나는 자녀입니다'),
            ),
            const SizedBox(height: 16),
            /// 부모 역할 선택 → [ParentScreen]으로 이동
            ElevatedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const ParentScreen()),
                );
              },
              child: const Text('나는 부모입니다'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 자녀(보호자) 화면 — 방 생성 및 부모 안부 시각 Realtime 수신
class ChildScreen extends StatefulWidget {
  const ChildScreen({super.key});

  @override
  State<ChildScreen> createState() => _ChildScreenState();
}

class _ChildScreenState extends State<ChildScreen> {
  /// 4자리 방 코드 입력 필드 컨트롤러
  final _codeController = TextEditingController();

  /// Supabase 통신 싱글톤 ([createRoom], [streamTime] 등)
  final _service = SupabaseService.instance;

  /// 방 생성에 성공한 뒤 저장되는 4자리 코드.
  /// null이면 아직 방이 만들어지지 않은 상태 → Realtime UI 숨김
  String? _roomCode;

  /// 방 만들기 실패 등 사용자에게 보여줄 오류 메시지
  String? _error;

  /// "N분 전" 문구를 1초마다 갱신하기 위한 주기 타이머.
  /// Realtime 이벤트 없이도 경과 시간 표시가 업데이트됩니다.
  Timer? _tickTimer;

  @override
  void dispose() {
    _tickTimer?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  /// 1초 간격 [Timer]를 시작해 [formatRelativeTime] 표시를 주기적으로 갱신합니다.
  ///
  /// 방 생성 성공 후 호출됩니다. 기존 타이머가 있으면 먼저 취소합니다.
  void _startTickTimer() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  /// [방 만들기] 버튼 핸들러 — 입력 코드로 Supabase에 방을 생성합니다.
  ///
  /// 1. 4자리 검증
  /// 2. [SupabaseService.createRoom] 호출
  /// 3. 성공 시 [_roomCode] 저장 및 타이머 시작 → [StreamBuilder] 활성화
  Future<void> _createRoom() async {
    final code = _codeController.text.trim();
    if (code.length != 4) {
      setState(() => _error = '4자리 코드를 입력하세요');
      return;
    }

    setState(() => _error = null);
    try {
      await _service.createRoom(code);
      setState(() => _roomCode = code);
      _startTickTimer();
    } catch (e) {
      setState(() => _error = '방 만들기 실패: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('자녀')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _codeController,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: '4자리 코드',
                counterText: '',
              ),
            ),
            ElevatedButton(
              onPressed: _createRoom,
              child: const Text('방 만들기'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 24),
            /// 방 생성 완료 후에만 Realtime 안부 시각 UI 표시
            if (_roomCode != null) ...[
              Text('방 코드: $_roomCode'),
              const SizedBox(height: 8),
              Expanded(
                child: StreamBuilder<List<Map<String, dynamic>>>(
                  /// [_roomCode]에 해당하는 connections 행 변경을 실시간 구독
                  stream: _service.streamTime(_roomCode!),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Text('스트림 오류: ${snapshot.error}');
                    }
                    if (!snapshot.hasData) {
                      return const Text('Realtime 연결 중...');
                    }
                    final rows = snapshot.data!;
                    if (rows.isEmpty) {
                      return const Text('데이터 없음');
                    }
                    /// 스트림 첫 행에서 last_active_time 파싱
                    final lastActive =
                        parseLastActive(rows.first['last_active_time']);
                    return Center(
                      child: Text(
                        formatRelativeTime(lastActive),
                        style: const TextStyle(fontSize: 24),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 부모(시니어) 화면 — 자녀 방에 연결 후 안부 시각 수동 갱신
class ParentScreen extends StatefulWidget {
  const ParentScreen({super.key});

  @override
  State<ParentScreen> createState() => _ParentScreenState();
}

class _ParentScreenState extends State<ParentScreen> {
  /// 자녀가 만든 4자리 방 코드 입력 컨트롤러
  final _codeController = TextEditingController();

  /// Supabase 통신 싱글톤
  final _service = SupabaseService.instance;

  /// [연결하기] 성공 후 저장되는 방 코드.
  /// null이면 코드 입력 UI, non-null이면 강제 업데이트 버튼 UI 표시
  String? _connectedCode;

  /// 연결/갱신 실패 시 표시할 오류 메시지
  String? _error;

  /// [연결하기] API 호출 중 여부 — 중복 탭 방지 및 버튼 비활성화용
  bool _loading = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  /// [연결하기] 버튼 핸들러 — 입력 코드의 방이 DB에 존재하는지 확인합니다.
  ///
  /// 1. 4자리 검증
  /// 2. [SupabaseService.roomExists]로 방 존재 확인
  /// 3. 성공 시 [_connectedCode] 저장 → 강제 업데이트 UI로 전환
  Future<void> _connect() async {
    final code = _codeController.text.trim();
    if (code.length != 4) {
      setState(() => _error = '4자리 코드를 입력하세요');
      return;
    }

    setState(() {
      _error = null;
      _loading = true;
    });

    try {
      final exists = await _service.roomExists(code);
      if (!exists) {
        setState(() {
          _error = '존재하지 않는 방 코드입니다';
          _loading = false;
        });
        return;
      }
      setState(() {
        _connectedCode = code;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = '연결 실패: $e';
        _loading = false;
      });
    }
  }

  /// [안부 강제 업데이트] 버튼 핸들러 — [_connectedCode] 방의 시각을 갱신합니다.
  ///
  /// [SupabaseService.updateTime] 호출 후 스낵바로 완료 피드백을 표시합니다.
  /// 자녀 앱 [StreamBuilder]가 Realtime으로 변경을 수신합니다.
  Future<void> _forceUpdate() async {
    if (_connectedCode == null) return;
    try {
      await _service.updateTime(_connectedCode!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('안부 시간 갱신 완료')),
        );
      }
    } catch (e) {
      setState(() => _error = '갱신 실패: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('부모')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: _connectedCode == null
            /// 미연결 상태: 코드 입력 + 연결하기
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    maxLength: 4,
                    decoration: const InputDecoration(
                      labelText: '자녀 방 코드 (4자리)',
                      counterText: '',
                    ),
                  ),
                  ElevatedButton(
                    onPressed: _loading ? null : _connect,
                    child: Text(_loading ? '연결 중...' : '연결하기'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                ],
              )
            /// 연결 완료 상태: 큰 강제 업데이트 버튼
            : Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('연결된 방: $_connectedCode'),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 120,
                      child: ElevatedButton(
                        onPressed: _forceUpdate,
                        child: const Text(
                          '안부 강제 업데이트 (테스트용)',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 20),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}
