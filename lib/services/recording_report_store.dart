part of 'database_service.dart';

/// Metadata is indexed for the history screen. Each completed analysis is one
/// atomic payload so an interruption cannot leave some notes missing.
class RecordingReportStore {
  const RecordingReportStore(this.database);

  final DatabaseService database;

  static Future<void> _createTable(Database db) async {
    await db.execute('''
      CREATE TABLE recording_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        recorded_at_ms INTEGER NOT NULL,
        audio_name TEXT UNIQUE,
        title TEXT NOT NULL,
        note TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        settings_json TEXT NOT NULL,
        practice_json TEXT NOT NULL,
        payload_version INTEGER,
        analysis BLOB
      )
    ''');
    await db.execute('''
      CREATE INDEX idx_recording_reports_date
      ON recording_reports(recorded_at_ms DESC, id DESC)
    ''');
  }

  Future<void> prepare({
    required String audioName,
    required int recordedAtMs,
    required String title,
    required String note,
    required ReportAnalysisSettings settings,
    ReportPracticeContext practice = const ReportPracticeContext(),
  }) async {
    final db = await database._db;
    await db.insert('recording_reports', {
      'audio_name': audioName,
      'recorded_at_ms': recordedAtMs,
      'title': title,
      'note': note,
      'settings_json': jsonEncode(settings.toJson()),
      'practice_json': jsonEncode(practice.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<({RecordingReportSummary summary, bool ready})?> findByAudio(
    String audioName,
  ) async {
    final db = await database._db;
    final rows = await db.query(
      'recording_reports',
      columns: [..._summaryColumns, 'payload_version'],
      where: 'audio_name = ?',
      whereArgs: [audioName],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (summary: _summary(row), ready: row['payload_version'] != null);
  }

  Future<void> complete(
    int id,
    RecordingReportAnalysis analysis, {
    ReportAnalysisSettings? settings,
  }) async {
    final db = await database._db;
    final compressed = Uint8List.fromList(
      gzip.encode(utf8.encode(jsonEncode(analysis.toJson()))),
    );
    final updated = await db.update(
      'recording_reports',
      {
        'duration_ms': analysis.durationMs,
        'payload_version': 1,
        'analysis': compressed,
        if (settings != null) 'settings_json': jsonEncode(settings.toJson()),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated != 1) throw StateError('Report draft is missing');
  }

  Future<List<RecordingReportSummary>> list() async {
    final db = await database._db;
    final rows = await db.query(
      'recording_reports',
      columns: _summaryColumns,
      where: 'payload_version IS NOT NULL',
      orderBy: 'recorded_at_ms DESC, id DESC',
    );
    return rows.map(_summary).toList();
  }

  Future<RecordingReport?> read(int id) async {
    final db = await database._db;
    final rows = await db.query(
      'recording_reports',
      where: 'id = ? AND payload_version IS NOT NULL',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['payload_version'] != 1) {
      throw const FormatException('Unsupported recording report format');
    }
    final decoded =
        jsonDecode(utf8.decode(gzip.decode(row['analysis'] as Uint8List)))
            as Map<String, dynamic>;
    return RecordingReport(
      summary: _summary(row),
      analysis: RecordingReportAnalysis.fromJson(decoded),
    );
  }

  Future<void> updateMetadata(int id, {String? title, String? note}) async {
    final values = {'title': ?title, 'note': ?note};
    if (values.isEmpty) return;
    final db = await database._db;
    await db.update(
      'recording_reports',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> detachAudio(String name) async {
    final db = await database._db;
    await db.update(
      'recording_reports',
      {'audio_name': null},
      where: 'audio_name = ?',
      whereArgs: [name],
    );
  }

  Future<void> delete(int id) async {
    final db = await database._db;
    await db.delete('recording_reports', where: 'id = ?', whereArgs: [id]);
  }

  static const _summaryColumns = [
    'id',
    'recorded_at_ms',
    'title',
    'note',
    'audio_name',
    'duration_ms',
    'settings_json',
    'practice_json',
  ];

  static RecordingReportSummary _summary(Map<String, Object?> row) =>
      RecordingReportSummary(
        id: row['id'] as int,
        recordedAtMs: row['recorded_at_ms'] as int,
        title: row['title'] as String,
        note: row['note'] as String,
        audioName: row['audio_name'] as String?,
        durationMs: row['duration_ms'] as int,
        settings: ReportAnalysisSettings.fromJson(
          jsonDecode(row['settings_json'] as String),
        ),
        practice: ReportPracticeContext.fromJson(
          jsonDecode(row['practice_json'] as String),
        ),
      );
}
