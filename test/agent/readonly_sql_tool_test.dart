import 'package:agentcore/agentcore.dart' hide AgentToolCallAudit;
import 'package:beecount/agent/memory/local_agent_memory_repository.dart';
import 'package:beecount/agent/tools/local_agent_tools.dart';
import 'package:beecount/ai/core/ai_extraction_engine.dart';
import 'package:beecount/data/db.dart' hide AgentToolCall;
import 'package:beecount/data/repositories/local/local_repository.dart';
import 'package:beecount/services/ai/ai_bookkeeper.dart';
import 'package:beecount/services/billing/bill_creation_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('validateReadonlySql', () {
    test('allows valid SELECT and WITH statements with trailing semicolon', () {
      expect(
        validateReadonlySql('  SELECT * FROM current_ledger_tx;  '),
        'SELECT * FROM current_ledger_tx',
      );
      expect(
        validateReadonlySql(
          'WITH s AS (SELECT amount FROM current_ledger_tx) SELECT SUM(amount) FROM s',
        ),
        contains('WITH s AS'),
      );
      expect(
        validateReadonlySql(
          "/* comment */ SELECT * FROM current_ledger_tx WHERE note LIKE '%DELETE;DROP%'",
        ),
        contains("'%DELETE;DROP%'"),
      );
      expect(
        validateReadonlySql(
          "-- line comment\nSELECT happened_month, SUM(ledger_amount) FROM current_ledger_tx GROUP BY happened_month",
        ),
        contains('GROUP BY happened_month'),
      );
    });

    test('rejects mutations, DDL, PRAGMA, ATTACH and multi-statement queries',
        () {
      const dangerous = <String>[
        '',
        '   ;  ',
        'INSERT INTO transactions VALUES (1)',
        'UPDATE transactions SET amount = 0',
        'DELETE FROM transactions',
        'DROP TABLE transactions',
        'ALTER TABLE transactions ADD COLUMN x TEXT',
        'CREATE TABLE hack (id INT)',
        'REPLACE INTO tags VALUES (1, "x")',
        'PRAGMA table_info(transactions)',
        'ATTACH DATABASE ":memory:" AS other',
        'VACUUM',
        'SELECT 1; DROP TABLE transactions',
        'WITH x AS (SELECT 1) DELETE FROM transactions',
      ];
      for (final sql in dangerous) {
        expect(
          () => validateReadonlySql(sql),
          throwsFormatException,
          reason: 'Should reject: $sql',
        );
      }
    });
  });

  group('BeeCountLocalAgentToolGateway.runReadonlySql', () {
    late BeeDatabase db;
    late LocalRepository repo;
    late BeeCountLocalAgentToolGateway gateway;
    late int ledgerA;
    late int ledgerB;

    setUp(() async {
      db = BeeDatabase.forTesting(NativeDatabase.memory());
      repo = LocalRepository(db);
      gateway = BeeCountLocalAgentToolGateway(
        repository: repo,
        database: db,
        bookkeeper: AiBookkeeper(
          repository: repo,
          engine: const DefaultAiExtractionEngine(),
          persister: BillCreationService(repo),
        ),
        memoryRepository: LocalAgentMemoryRepository(db),
      );

      ledgerA = await db.into(db.ledgers).insert(
            LedgersCompanion.insert(
                name: '主账本', currency: const Value('CNY')),
          );
      ledgerB = await db.into(db.ledgers).insert(
            LedgersCompanion.insert(
                name: '副账本', currency: const Value('CNY')),
          );

      final foodId = await db.into(db.categories).insert(
            CategoriesCompanion.insert(name: '餐饮', kind: 'expense'),
          );
      final carId = await db.into(db.categories).insert(
            CategoriesCompanion.insert(name: '汽车', kind: 'expense'),
          );
      final cashId = await db.into(db.accounts).insert(
            AccountsCompanion.insert(ledgerId: ledgerA, name: '现金'),
          );
      final tagId = await db.into(db.tags).insert(
            TagsCompanion.insert(name: '摩托'),
          );

      final tx1 = await db.into(db.transactions).insert(
            TransactionsCompanion.insert(
              ledgerId: ledgerA,
              type: 'expense',
              amount: 26.9,
              categoryId: Value(foodId),
              accountId: Value(cashId),
              happenedAt: Value(DateTime(2026, 12, 23, 19, 15)),
              note: const Value('[买菜] 晚餐食材'),
              currencyCode: const Value('CNY'),
              nativeAmount: const Value(26.9),
            ),
          );
      final tx2 = await db.into(db.transactions).insert(
            TransactionsCompanion.insert(
              ledgerId: ledgerA,
              type: 'expense',
              amount: 467.0,
              categoryId: Value(carId),
              accountId: Value(cashId),
              happenedAt: Value(DateTime(2026, 9, 7, 10, 0)),
              note: const Value('[修车养车] 记录仪'),
              currencyCode: const Value('CNY'),
              nativeAmount: const Value(467.0),
            ),
          );
      await db.into(db.transactions).insert(
            TransactionsCompanion.insert(
              ledgerId: ledgerA,
              type: 'expense',
              amount: 999.0,
              categoryId: Value(carId),
              accountId: Value(cashId),
              happenedAt: Value(DateTime(2026, 9, 8, 10, 0)),
              note: const Value('[不计统计]'),
              excludeFromStats: const Value(true),
            ),
          );
      // 副账本记录，必须被 current_ledger_tx 隔离
      await db.into(db.transactions).insert(
            TransactionsCompanion.insert(
              ledgerId: ledgerB,
              type: 'expense',
              amount: 88888.0,
              categoryId: Value(carId),
              happenedAt: Value(DateTime(2026, 9, 9, 10, 0)),
              note: const Value('SECRET_OTHER_LEDGER'),
            ),
          );
      await db.into(db.transactionTags).insert(
            TransactionTagsCompanion.insert(
              transactionId: tx2,
              tagId: tagId,
            ),
          );
      expect(tx1, isPositive);
    });

    tearDown(() async => db.close());

    test('isolates current ledger and exposes formatted columns and tags',
        () async {
      final result = await gateway.runReadonlySql(
        ledgerId: ledgerA,
        sql: '''
          SELECT type, ledger_amount, category_name, account_name, note,
                 happened_year, happened_month, happened_date,
                 exclude_from_stats, tags
          FROM current_ledger_tx
          WHERE exclude_from_stats = 0
          ORDER BY ledger_amount DESC
        ''',
      );

      expect(result['rowCount'], 2);
      expect(result['truncated'], false);
      final rows = (result['rows'] as List).cast<Map<String, Object?>>();
      expect(rows.first['ledger_amount'], 467.0);
      expect(rows.first['category_name'], '汽车');
      expect(rows.first['account_name'], '现金');
      expect(rows.first['happened_year'], '2026');
      expect(rows.first['happened_month'], '2026-09');
      expect(rows.first['happened_date'], '2026-09-07');
      expect(rows.first['tags'], '摩托');
      expect(rows.last['note'], '[买菜] 晚餐食材');
    });

    test('supports aggregation and enforces maxRows truncation flag', () async {
      final agg = await gateway.runReadonlySql(
        ledgerId: ledgerA,
        sql: '''
          SELECT happened_month, COUNT(*) AS cnt, ROUND(SUM(ledger_amount), 2) AS total
          FROM current_ledger_tx
          WHERE exclude_from_stats = 0
          GROUP BY happened_month
          ORDER BY total DESC
        ''',
        maxRows: 1,
      );

      expect(agg['rowCount'], 1);
      expect(agg['totalFetched'], 2);
      expect(agg['truncated'], true);
      final row = (agg['rows'] as List).first as Map<String, Object?>;
      expect(row['happened_month'], '2026-09');
      expect(row['total'], 467.0);
    });

    test('returns retryable error payload from LocalAgentTools on bad SQL',
        () async {
      final tools = LocalAgentTools(
        scope: AgentScope(id: 'user-1', ledgerId: ledgerA),
        gateway: gateway,
      ).build();

      final res = await tools['run_readonly_sql']!.execute(
        AgentToolCall(
          id: 'c1',
          name: 'run_readonly_sql',
          arguments: const {'sql': 'DELETE FROM transactions'},
        ),
      );

      expect(res['error'], 'sql_rejected');
      expect(res['retryable'], true);
    });
  });
}
