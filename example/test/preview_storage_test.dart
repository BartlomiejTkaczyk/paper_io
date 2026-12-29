import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io_example/preview_storage.dart';

void main() {
  late Directory root;

  /// The copies of the example that run now. Each is a [PreviewStorage],
  /// because that is all of a copy these tests need.
  final running = <PreviewStorage>[];

  Future<PreviewStorage> start() async {
    final copy = await PreviewStorage.open(root);
    running.add(copy);
    return copy;
  }

  Future<void> end(PreviewStorage copy) async {
    running.remove(copy);
    await copy.close();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('paper_io_example_test_');
  });

  tearDown(() async {
    for (final copy in running.toList()) {
      await end(copy);
    }
    await root.delete(recursive: true);
  });

  test('the only copy deletes the folders of earlier runs', () async {
    final left = await _folderWithPage(root, 'scan_left');

    await start();

    expect(await left.exists(), isFalse);
  });

  test('a copy that starts later keeps the folders of a running one', () async {
    final first = await start();
    final theirs = await first.createFolder();
    await _addPage(theirs);

    await start();

    expect(await theirs.exists(), isTrue);
  });

  test('a copy that ends deletes its own folders only', () async {
    final first = await start();
    final second = await start();
    final theirs = await first.createFolder();
    final mine = await second.createFolder();
    await _addPage(theirs);
    await _addPage(mine);

    await end(second);

    expect(await mine.exists(), isFalse);
    expect(await theirs.exists(), isTrue);
  });

  test('a start after the last copy ended deletes what is left', () async {
    final first = await start();
    // Not one of its own folders, so ending the copy leaves it.
    final left = await _folderWithPage(root, 'scan_left');
    await end(first);
    expect(await left.exists(), isTrue);

    await start();

    expect(await left.exists(), isFalse);
  });

  test('a folder with an open file stays until it can be deleted', () async {
    final copy = await start();
    final folder = await copy.createFolder();
    final open = await (await _addPage(folder)).open();
    try {
      await copy.clear();
      expect(await folder.exists(), isTrue);
    } finally {
      await open.close();
    }

    await copy.clear();

    expect(await folder.exists(), isFalse);
  });

  test('a copy that ends waits for a folder that is in use', () async {
    final copy = await start();
    final folder = await copy.createFolder();
    final open = await (await _addPage(folder)).open();
    final released = Future<void>.delayed(
      const Duration(milliseconds: 200),
      open.close,
    );

    await end(copy);

    expect(await folder.exists(), isFalse);
    await released;
  });

  test('a copy that ends leaves a folder that stays in use', () async {
    final copy = await start();
    final folder = await copy.createFolder();
    final open = await (await _addPage(folder)).open();
    try {
      await end(copy).timeout(const Duration(seconds: 5));
      expect(await folder.exists(), isTrue);
    } finally {
      await open.close();
    }
  });

  test('copies that start at the same time all open', () async {
    await _folderWithPage(root, 'scan_left');

    final copies = await Future.wait([start(), start(), start()])
        .timeout(const Duration(seconds: 10));

    expect(copies, hasLength(3));
  });

  test('reports a folder that cannot be used', () async {
    final file = await File('${root.path}${Platform.pathSeparator}taken')
        .create();

    await expectLater(
      PreviewStorage.open(Directory(file.path)),
      throwsA(isA<FileSystemException>()),
    );
  });
}

Future<Directory> _folderWithPage(Directory root, String name) async {
  final folder = await Directory('${root.path}${Platform.pathSeparator}$name')
      .create();
  await _addPage(folder);
  return folder;
}

Future<File> _addPage(Directory folder) =>
    File('${folder.path}${Platform.pathSeparator}page_0.png')
        .writeAsString('page');
