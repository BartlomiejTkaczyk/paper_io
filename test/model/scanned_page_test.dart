import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  late Directory folder;
  late File file;
  late ScannedPage page;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('paper_io_page_test');
    file = File('${folder.path}${Platform.pathSeparator}page.png');
    await file.writeAsBytes([1, 2, 3]);
    page = ScannedPage(
      index: 0,
      width: 2480,
      height: 3508,
      dpiX: 300,
      dpiY: 300,
      colorMode: ColorMode.grayscale,
      format: ImageFormat.png,
      path: file.path,
    );
  });

  tearDown(() => folder.delete(recursive: true));

  test('withFile hands over the file and deletes it afterwards', () async {
    final length = await page.withFile((path) async {
      expect(path, file.path);
      return File(path).length();
    });

    expect(length, 3);
    expect(await file.exists(), isFalse);
    expect(page.isAvailable, isFalse);
  });

  test('withFile deletes the file when the action throws', () async {
    await expectLater(
      page.withFile<void>((_) => throw const FormatException('bad image')),
      throwsFormatException,
    );

    expect(await file.exists(), isFalse);
  });

  test('the action may move the file away to keep it', () async {
    final kept = '${folder.path}${Platform.pathSeparator}kept.png';

    await page.withFile((path) => File(path).rename(kept));

    expect(await File(kept).readAsBytes(), [1, 2, 3]);
  });

  test('readBytes returns the image and deletes the file', () async {
    expect(await page.readBytes(), [1, 2, 3]);
    expect(await file.exists(), isFalse);
  });

  test('the image can be taken once', () async {
    await page.readBytes();

    await expectLater(page.readBytes(), throwsStateError);
    await expectLater(page.withFile((_) {}), throwsStateError);
  });

  test('the image cannot be taken while it is in use', () async {
    await page.withFile((_) async {
      await expectLater(page.readBytes(), throwsStateError);
      expect(await file.exists(), isTrue);
    });
  });

  test('a page whose file was deleted reports that it is gone', () async {
    await file.delete();
    var called = false;

    await expectLater(
      page.withFile((_) => called = true),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('gone')),
      ),
    );
    expect(called, isFalse);
    expect(page.isAvailable, isFalse);
  });

  test('a page is not available once its file is gone', () async {
    expect(page.isAvailable, isTrue);

    await file.delete();

    expect(page.isAvailable, isFalse);
  });

  test('discard deletes the file', () async {
    await page.discard();

    expect(await file.exists(), isFalse);
    expect(page.isAvailable, isFalse);
    await expectLater(page.readBytes(), throwsStateError);
  });

  test('discard after the image was taken does nothing', () async {
    await page.readBytes();

    await page.discard();
  });
}
