import 'package:supabase_flutter/supabase_flutter.dart';

/// 한국 표준시(KST)와 UTC 사이의 시차.
/// Dart의 [DateTime.now]는 기기 로컬 시간을 반환하므로,
/// 기기 설정과 무관하게 항상 KST로 저장하려면 UTC에 이 값을 더합니다.
const _kstOffset = Duration(hours: 9);

/// 현재 시각을 한국 시간(KST, UTC+9) 기준 ISO 8601 문자열로 변환합니다.
///
/// Supabase `timestamptz` 컬럼에 저장할 때 사용합니다.
/// 반환 예: `2026-06-23T13:05:25+09:00`
///
/// [DateTime.now().toUtc]로 UTC 기준 시각을 구한 뒤 9시간을 더해 KST 시각을 계산하고,
/// `+09:00` 오프셋을 붙여 PostgreSQL이 한국 시간으로 해석하도록 합니다.
String nowKoreaIsoString() {
  /// UTC 기준 현재 시각에 9시간을 더한 KST 시각
  final kst = DateTime.now().toUtc().add(_kstOffset);

  /// 월·일·시·분·초를 두 자리 문자열로 맞추는 로컬 헬퍼 (예: 3 → "03")
  String two(int n) => n.toString().padLeft(2, '0');

  return '${kst.year}-${two(kst.month)}-${two(kst.day)}'
      'T${two(kst.hour)}:${two(kst.minute)}:${two(kst.second)}+09:00';
}

/// Supabase `connections` 테이블과 통신하는 1:1 MVP 서비스.
///
/// 테이블 스키마:
/// - `id` (text, PK): 4자리 방 코드
/// - `last_active_time` (timestamptz): 부모의 마지막 안부 확인 시각
///
/// 싱글톤 패턴으로 앱 전역에서 하나의 인스턴스만 사용합니다.
class SupabaseService {
  /// 외부에서 직접 생성하지 못하도록 하는 private 생성자
  SupabaseService._();

  /// 앱 전역에서 공유하는 [SupabaseService] 단일 인스턴스
  static final SupabaseService instance = SupabaseService._();

  /// [Supabase.initialize]로 초기화된 Supabase REST/Realtime 클라이언트.
  /// 모든 DB 읽기·쓰기·스트림 구독은 이 클라이언트를 통해 수행합니다.
  SupabaseClient get client => Supabase.instance.client;

  /// 4자리 코드를 방 ID로 하여 `connections` 테이블에 새 행을 생성합니다.
  ///
  /// [code]: 자녀가 입력한 4자리 방 코드 (예: "1234")
  ///
  /// 방 생성 시 `last_active_time`도 함께 [nowKoreaIsoString]으로 초기화합니다.
  /// 동일한 [code]가 이미 존재하면 DB unique 제약으로 insert가 실패합니다.
  Future<void> createRoom(String code) async {
    await client.from('connections').insert({
      'id': code,
      'last_active_time': nowKoreaIsoString(),
    });
  }

  /// 특정 방의 `last_active_time`을 현재 한국 시간으로 갱신합니다.
  ///
  /// [code]: 갱신할 방의 4자리 ID
  ///
  /// 부모가 [안부 강제 업데이트] 버튼을 누를 때 호출되며,
  /// 자녀 앱의 Realtime 스트림([streamTime])을 통해 변경이 전달됩니다.
  Future<void> updateTime(String code) async {
    await client.from('connections').update({
      'last_active_time': nowKoreaIsoString(),
    }).eq('id', code);
  }

  /// 해당 4자리 코드의 방이 DB에 존재하는지 확인합니다.
  ///
  /// [code]: 조회할 4자리 방 코드
  ///
  /// 반환값: 행이 있으면 `true`, 없으면 `false`
  /// 부모 앱에서 [연결하기] 전에 유효한 방인지 검증할 때 사용합니다.
  Future<bool> roomExists(String code) async {
    /// `id` 컬럼만 조회해 네트워크 부담을 최소화
    final row = await client
        .from('connections')
        .select('id')
        .eq('id', code)
        .maybeSingle();
    return row != null;
  }

  /// 특정 방 코드의 `connections` 행 변경을 실시간으로 구독하는 스트림.
  ///
  /// [code]: 구독할 4자리 방 ID
  ///
  /// Supabase Realtime을 사용하며, `last_active_time`이 UPDATE되면
  /// 새 데이터가 스트림으로 emit됩니다.
  /// 자녀 앱 [ChildScreen]의 [StreamBuilder]에서 사용합니다.
  Stream<List<Map<String, dynamic>>> streamTime(String code) {
    return client
        .from('connections')
        .stream(primaryKey: ['id'])
        .eq('id', code);
  }
}
