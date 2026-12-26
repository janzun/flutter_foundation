import 'dart:io';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:core_arch/core_arch.dart';

class _TestState extends BaseUiState {
  final int count;
  const _TestState(this.count);

  @override
  bool operator ==(Object other) => other is _TestState && other.count == count;

  @override
  int get hashCode => count.hashCode;

  @override
  String toString() => '_TestState($count)';
}

class _TestEvent extends BaseUiEvent {
  final String msg;
  const _TestEvent(this.msg);
}

class _TestViewModel extends BaseViewModel<_TestState, _TestEvent> {
  _TestViewModel() : super(const _TestState(0));

  void increment() => updateUiState((s) => _TestState(s.count + 1));
  void notify(String msg) => sendUiEvent(_TestEvent(msg));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Result & ViewState Tests', () {
    test('Ok result behaves as expected', () {
      const result = Result.ok('hello');
      expect(result.isOk, isTrue);
      expect(result.isErr, isFalse);
      expect(result.valueOrNull, 'hello');
      expect(result.errorOrNull, isNull);

      final mapped = result.map((v) => v.length);
      expect(mapped.valueOrNull, 5);
      expect(result.fold((v) => 'ok:$v', (e) => 'err:${e.code}'), 'ok:hello');
    });

    test('Err result behaves as expected', () {
      const err = Result<String>.err(
        AppException(code: 'TEST_ERR', message: 'Test message'),
      );
      expect(err.isOk, isFalse);
      expect(err.isErr, isTrue);
      expect(err.valueOrNull, isNull);
      expect(err.errorOrNull?.code, 'TEST_ERR');
      expect(err.fold((v) => 'ok:$v', (e) => 'err:${e.code}'), 'err:TEST_ERR');
    });

    test('BaseViewModel ignores updates and events after dispose', () {
      final vm = _TestViewModel();
      final received = <String>[];
      vm.listenEvent((e) => received.add(e.msg));
      vm.increment();
      expect(vm.uiState.count, 1);

      vm.dispose();
      expect(vm.isDisposed, isTrue);
      expect(() => vm.increment(), returnsNormally);
      expect(() => vm.notify('after_dispose'), returnsNormally);
      expect(vm.uiState.count, 1);
    });

    test('ViewState getters work properly', () {
      expect(ViewState.loading.isLoading, isTrue);
      expect(ViewState.empty.isEmpty, isTrue);
      expect(ViewState.error.isError, isTrue);
      expect(ViewState.success.isSuccess, isTrue);
      expect(ViewState.idle.isIdle, isTrue);
    });
  });

  group('DioClient & Guard Tests', () {
    test('DioClient.guard catches normal execution and returns Ok', () async {
      final res = await DioClient.guard<String>(() async {
        return 'success_data';
      });

      expect(res.isOk, isTrue);
      expect(res.valueOrNull, 'success_data');
    });

    test('DioClient.guard catches AppException and returns Err', () async {
      final res = await DioClient.guard<String>(() async {
        throw const AppException(code: 'CUSTOM_ERR', message: 'Custom Fail');
      });

      expect(res.isErr, isTrue);
      expect(res.errorOrNull?.code, 'CUSTOM_ERR');
    });

    test('DioClient.guard safely parses nested Map/List error payloads without TypeError', () async {
      final mapRes = await DioClient.guard<String>(() async {
        final req = RequestOptions(path: '/test');
        throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: req,
            statusCode: 400,
            data: {
              'error': {'code': 'INVALID_PARAM', 'message': 'Nested bad request'},
            },
          ),
        );
      });
      expect(mapRes.isErr, isTrue);
      expect(mapRes.errorOrNull?.code, 'INVALID_PARAM');
      expect(mapRes.errorOrNull?.message, 'Nested bad request');

      final listRes = await DioClient.guard<String>(() async {
        final req = RequestOptions(path: '/test');
        throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: req,
            statusCode: 422,
            data: {'message': ['field A required', 'field B invalid']},
          ),
        );
      });
      expect(listRes.isErr, isTrue);
      expect(listRes.errorOrNull?.message, 'field A required; field B invalid');
    });
  });

  group('FileUtil Tests', () {
    test('writeString and readString works atomically', () async {
      final tempDir = Directory.systemTemp.createTempSync('file_util_test_');
      addTearDown(() => FileUtil.deleteDir(tempDir.path));
      final testFilePath = '${tempDir.path}/sub_dir/test.txt';

      // 1. 自动递归建目录 + 原子写入
      final file = await FileUtil.writeString(testFilePath, 'Hello FileUtil');
      expect(file.existsSync(), isTrue);
      expect(FileUtil.exists(testFilePath), isTrue);

      // 2. 读取文本
      final content = await FileUtil.readString(testFilePath);
      expect(content, 'Hello FileUtil');

      // 3. 读取不存在文件安全返回 null
      final nonExist = await FileUtil.readString('${tempDir.path}/none.txt');
      expect(nonExist, isNull);
    });

    test('zip and unzip works seamlessly', () async {
      final tempDir = Directory.systemTemp.createTempSync('zip_test_');
      addTearDown(() => FileUtil.deleteDir(tempDir.path));
      await FileUtil.writeString('${tempDir.path}/f1.txt', 'Content 1');
      await FileUtil.writeString('${tempDir.path}/sub/f2.txt', 'Content 2');

      final zipPath = '${tempDir.path}/test_archive.zip';
      final zipFile = await FileUtil.zipDirectory(
        sourceDir: tempDir,
        targetZipPath: zipPath,
      );
      expect(zipFile.existsSync(), isTrue);

      final extractDir = '${tempDir.path}/extracted';
      await FileUtil.unzipFile(zipFile: zipFile, targetDirPath: extractDir);
      expect(FileUtil.exists('$extractDir/f1.txt'), isTrue);
      expect(FileUtil.exists('$extractDir/sub/f2.txt'), isTrue);
    });

    test('unzipFile blocks Zip Slip path traversal and enforces maxTotalBytes', () async {
      final tempDir = Directory.systemTemp.createTempSync('zip_slip_test_');
      addTearDown(() => FileUtil.deleteDir(tempDir.path));

      final archive = Archive()
        ..addFile(ArchiveFile.string('safe.txt', 'ok'))
        ..addFile(ArchiveFile.string('../escape.txt', 'evil'))
        ..addFile(ArchiveFile.string('sub/../../escape2.txt', 'evil2'))
        ..addFile(ArchiveFile.symlink('bad_link', '/etc/passwd'));
      final zipBytes = ZipEncoder().encode(archive);
      final zipFile = File('${tempDir.path}/attack.zip');
      await zipFile.writeAsBytes(zipBytes);

      final extractDir = '${tempDir.path}/out';
      await FileUtil.unzipFile(zipFile: zipFile, targetDirPath: extractDir);
      expect(File('$extractDir/safe.txt').existsSync(), isTrue);
      expect(File('${tempDir.path}/escape.txt').existsSync(), isFalse);
      expect(File('${tempDir.path}/escape2.txt').existsSync(), isFalse);
      expect(Link('$extractDir/bad_link').existsSync(), isFalse);

      // Zip bomb size cap check
      expect(
        () => FileUtil.unzipFile(
          zipFile: zipFile,
          targetDirPath: '${tempDir.path}/out_capped',
          maxTotalBytes: 1,
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('EventBus Tests', () {
    test('EventBus emits and listens correctly', () async {
      final events = <String>[];
      final sub = EventBus.on<String>().listen((event) {
        events.add(event);
      });

      EventBus.emit('event_1');
      EventBus.emit('event_2');

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events, equals(['event_1', 'event_2']));
      await sub.cancel();
    });
  });

  group('Extensions Tests', () {
    test('DateExtension formats correctly', () {
      final date = DateTime(2026, 11, 10, 15, 30);
      expect(date.toFormattedDate(pattern: 'yyyy-MM-dd'), '2026-11-10');
      expect(date.toUtcIso8601String().contains('2026-11-10'), isTrue);
      expect(
        DateTime.now().subtract(const Duration(seconds: 50)).timeAgo(),
        'Just now',
      );
    });

    test('NumExtension formats currency and bytes correctly', () {
      expect(1299.99.toCurrency(symbol: '\$'), '\$1,299.99');
      expect(1024.toByteSizeString(), '1.0 KB');
      expect((1024 * 1024 * 2.5).toByteSizeString(), '2.5 MB');
    });

    test('StringExtension masks email and phone correctly', () {
      expect('alex.smith@gmail.com'.isEmail, isTrue);
      expect('invalid-email'.isEmail, isFalse);
      expect('alex.smith@gmail.com'.maskEmail(), 'al***h@gmail.com');
      expect('ab@gmail.com'.maskEmail(), 'a***@gmail.com');
      expect('+16501234567'.maskPhone(), '+165***4567');
      expect('1234567'.maskPhone(), '12***67');
      expect('https://google.com'.isUrl, isTrue);
      expect('https://'.isUrl, isFalse);
      expect('http:'.isUrl, isFalse);
    });

    test('BrowserUtil rejects non-http(s) schemes', () async {
      expect(await BrowserUtil.open('javascript:alert(1)'), isFalse);
      expect(await BrowserUtil.open('file:///etc/passwd'), isFalse);
      expect(await BrowserUtil.open('https://'), isFalse);
    });
  });

  group('Widget & Lifecycle Regression Tests', () {
    testWidgets('DebounceButton renders enabled ElevatedButton and debounces taps',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DebounceButton(
              debounceDuration: const Duration(milliseconds: 500),
              onPressed: () => taps++,
              child: const Text('Submit'),
            ),
          ),
        ),
      );

      final btn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(btn.onPressed, isNotNull);

      await tester.tap(find.text('Submit'));
      await tester.tap(find.text('Submit'));
      expect(taps, 1);
    });

    testWidgets('ToastUtil.showLoading + immediate hideLoading does not lock UI',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: ToastUtil.navigatorKey,
          home: const Scaffold(body: Text('Home')),
        ),
      );

      ToastUtil.showLoading(message: 'Working');
      ToastUtil.hideLoading();
      await tester.pumpAndSettle();

      expect(find.text('Working'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('FadeSlideTransition cancels delay timer cleanly on dispose',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FadeSlideTransition(
            delay: Duration(seconds: 5),
            child: Text('Delayed'),
          ),
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      // Succeeds without pending Timer assertion failure
    });
  });
}
