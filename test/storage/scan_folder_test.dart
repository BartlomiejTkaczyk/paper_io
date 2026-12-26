import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/src/storage/scan_folder.dart';

void main() {
  late Directory root;
  final now = DateTime(2026, 12, 23, 12);
  final opened = <ScanFolder>[];

  String join(String folder, String name) =>
      '$folder${Platform.pathSeparator}$name';

  ScanFolder openFolder({String? sessionId, Duration? pageLifetime}) {
    final folder = pageLifetime == null
        ? ScanFolder(root: root.path, sessionId: sessionId)
        : ScanFolder(
            root: root.path,
            sessionId: sessionId,
            pageLifetime: pageLifetime,
          );
    opened.add(folder);
    return folder..open();
  }

  Future<File> create(
    String folder,
    String name, {
    Duration age = Duration.zero,
  }) async {
    await Directory(folder).create(recursive: true);
    final file = File(join(folder, name));
    await file.writeAsBytes([1]);
    await file.setLastModified(now.subtract(age));
    return file;
  }

  /// What a session that crashed leaves: its folder and a free lock file.
  Future<File> createDeadSession(String session) async {
    await File(join(root.path, '$session.lock')).create();
    return create(join(root.path, session), 'page-0001.png');
  }

  /// Waits for what `close` leaves for the moment the last page in use is
  /// done: the lock file is the last thing to go.
  Future<void> closeFinished(String session) async {
    final lockFile = File(join(root.path, '$session.lock'));
    for (var i = 0; i < 500 && lockFile.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// A scan of [folder] that ended at [time].
  void scanEndedAt(ScanFolder folder, DateTime time) {
    folder.beginScan();
    folder.endScan(now: time);
  }

  ScannedPage pageFor(File file) => ScannedPage(
    index: 0,
    width: 1,
    height: 1,
    dpiX: 300,
    dpiY: 300,
    colorMode: ColorMode.color,
    format: ImageFormat.png,
    path: file.path,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('paper_io_folder_test');
  });

  tearDown(() async {
    for (final folder in opened) {
      await folder.close();
    }
    opened.clear();
    await root.delete(recursive: true);
  });

  test('open creates a folder of its own and a lock next to it', () async {
    final folder = openFolder(sessionId: '0a1b2c3d');

    expect(folder.directory, join(root.path, '0a1b2c3d'));
    expect(await Directory(folder.directory).exists(), isTrue);
    expect(await File(join(root.path, '0a1b2c3d.lock')).exists(), isTrue);
    expect(folder.isOpen, isTrue);
  });

  test('each instance has its own session', () {
    final first = openFolder();
    final second = openFolder();

    expect(first.sessionId, matches(RegExp(r'^[0-9a-f]{8}$')));
    expect(first.sessionId, isNot(second.sessionId));
  });

  test('a session name in use cannot be opened again', () {
    openFolder(sessionId: 'aaaaaaaa');

    expect(
      () => ScanFolder(root: root.path, sessionId: 'aaaaaaaa').open(),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a folder that cannot be created leaves no lock behind', () async {
    // A file sits where the session's folder should be.
    await File(join(root.path, 'aaaaaaaa')).create();
    final folder = ScanFolder(root: root.path, sessionId: 'aaaaaaaa');

    expect(folder.open, throwsA(isA<FileSystemException>()));
    expect(folder.isOpen, isFalse);
    expect(await File(join(root.path, 'aaaaaaaa.lock')).exists(), isFalse);
  });

  test('defaults to a folder in the temporary folder', () {
    expect(ScanFolder().root, join(Directory.systemTemp.path, 'paper_io'));
  });

  test('a root that ends with a separator gets no second one', () {
    for (final drive in [r'C:\', 'C:/']) {
      expect(
        ScanFolder(root: drive, sessionId: 'aaaaaaaa').directory,
        '${drive}aaaaaaaa',
      );
    }
  });

  test('the root must be an absolute path', () {
    for (final path in [
      '',
      'scans',
      r'.\scans',
      r'C:scans',
      r'\scans',
      // A network path needs both a server and a share.
      r'\\',
      r'\\server',
      r'\\server\',
    ]) {
      expect(() => ScanFolder(root: path), throwsArgumentError, reason: path);
    }
    for (final path in [r'C:\Scans', 'D:/Scans', r'\\server\share\scans']) {
      expect(ScanFolder(root: path).root, path);
    }
  });

  test('the page lifetime must be more than zero', () {
    for (final lifetime in [Duration.zero, const Duration(seconds: -1)]) {
      expect(
        () => ScanFolder(root: root.path, pageLifetime: lifetime),
        throwsArgumentError,
        reason: '$lifetime',
      );
    }
    expect(ScanFolder(root: root.path).pageLifetime.inHours, 24);
    expect(
      ScanFolder(
        root: root.path,
        pageLifetime: const Duration(days: 7),
      ).pageLifetime.inDays,
      7,
    );
  });

  group('removeExpired', () {
    test('deletes own files older than the page lifetime', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 2));
      final expired = await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 3),
      );
      final anyName = await create(
        folder.directory,
        'whatever.dat',
        age: const Duration(hours: 3),
      );
      final waiting = await create(
        folder.directory,
        'page-0002.png',
        age: const Duration(hours: 1),
      );

      await folder.removeExpired(now: now);

      expect(await expired.exists(), isFalse);
      expect(await anyName.exists(), isFalse);
      expect(await waiting.exists(), isTrue);
    });

    test('does not touch another session', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 1));
      final other = openFolder();
      final theirs = await create(
        other.directory,
        'page-0001.png',
        age: const Duration(days: 3),
      );

      await folder.removeExpired(now: now);

      expect(await theirs.exists(), isTrue);
    });

    test('leaves alone a page the application is working on', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 1));
      final file = await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 3),
      );
      final page = ScannedPage(
        index: 0,
        width: 1,
        height: 1,
        dpiX: 300,
        dpiY: 300,
        colorMode: ColorMode.color,
        format: ImageFormat.png,
        // Named differently from how the folder lists it.
        path: file.path.replaceAll(r'\', '/').toUpperCase(),
      );

      await page.withFile((path) async {
        await folder.removeExpired(now: now);
        expect(await file.exists(), isTrue);
      });

      // The page itself deletes the file once the application is done.
      expect(await file.exists(), isFalse);
    });

    test('deletes an expired file again once it is not in use', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 1));
      final file = await create(folder.directory, 'page-0001.png');
      await pageFor(file).discard();
      await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 3),
      );

      await folder.removeExpired(now: now);

      expect(await file.exists(), isFalse);
    });
  });

  group('beginScan', () {
    test('opens the folder for the first scan and names it', () async {
      final folder = ScanFolder(root: root.path, sessionId: 'aaaaaaaa');
      opened.add(folder);

      expect(folder.isOpen, isFalse);
      expect(folder.beginScan(), join(root.path, 'aaaaaaaa'));

      expect(folder.isOpen, isTrue);
      expect(await Directory(folder.directory).exists(), isTrue);
      expect(folder.beginScan(), folder.directory);
    });

    test('fails when the folder cannot be created', () async {
      // A file sits where the session's folder should be.
      await File(join(root.path, 'aaaaaaaa')).create();
      final folder = ScanFolder(root: root.path, sessionId: 'aaaaaaaa');

      expect(folder.beginScan, throwsA(isA<FileSystemException>()));
      expect(folder.isOpen, isFalse);
    });

    test('keeps the pages from expiring while the scan runs', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 2));
      final page = await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 3),
      );

      folder.beginScan();
      await folder.removeExpired(now: now);

      expect(await page.exists(), isTrue);
    });
  });

  group('endScan', () {
    test('starts the lifetime of the pages written before it', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 2));
      final scanned = await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 3),
      );

      // A long scan: its first page is three hours old when it ends.
      scanEndedAt(folder, now);
      await folder.removeExpired(now: now);

      expect(await scanned.exists(), isTrue);

      await folder.removeExpired(now: now.add(const Duration(hours: 3)));

      expect(await scanned.exists(), isFalse);
    });

    test(
      'counts a page from the end of its own scan, not a later one',
      () async {
        final folder = openFolder(pageLifetime: const Duration(hours: 2));
        final ofTheFirstScan = await create(
          folder.directory,
          'page-0001.png',
          age: const Duration(hours: 5),
        );
        scanEndedAt(folder, now.subtract(const Duration(hours: 4)));
        final ofTheSecondScan = await create(
          folder.directory,
          'page-0002.png',
          age: const Duration(hours: 1),
        );
        scanEndedAt(folder, now);

        await folder.removeExpired(now: now);

        expect(await ofTheFirstScan.exists(), isFalse);
        expect(await ofTheSecondScan.exists(), isTrue);
      },
    );

    test(
      'a file written after the last end is as old as its writing',
      () async {
        final folder = openFolder(pageLifetime: const Duration(hours: 2));
        scanEndedAt(folder, now.subtract(const Duration(hours: 6)));
        final old = await create(
          folder.directory,
          'page-0001.png',
          age: const Duration(hours: 3),
        );
        final fresh = await create(
          folder.directory,
          'page-0002.png',
          age: const Duration(hours: 1),
        );

        await folder.removeExpired(now: now);

        expect(await old.exists(), isFalse);
        expect(await fresh.exists(), isTrue);
      },
    );

    test('keeps the lifetime of each page exact after many scans', () async {
      final folder = openFolder(pageLifetime: const Duration(hours: 2));
      final heldOld = await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 20),
      );
      for (var hoursAgo = 19; hoursAgo >= 3; hoursAgo--) {
        scanEndedAt(folder, now.subtract(Duration(hours: hoursAgo)));
      }
      final recent = await create(
        folder.directory,
        'page-0002.png',
        age: const Duration(minutes: 150),
      );
      scanEndedAt(folder, now.subtract(const Duration(hours: 1)));
      scanEndedAt(folder, now);

      // Even if an old expired file was in use during one cleanup, a later
      // cleanup still treats it as expired rather than part of a newer scan.
      await pageFor(heldOld).withFile((_) async {
        await folder.removeExpired(now: now);
        expect(await heldOld.exists(), isTrue);
        expect(await recent.exists(), isTrue);
      });
      // Recreate the file at the same old timestamp to simulate an external
      // handle releasing it before the next cleanup.
      await create(
        folder.directory,
        'page-0001.png',
        age: const Duration(hours: 20),
      );

      await folder.removeExpired(now: now);

      expect(await heldOld.exists(), isFalse);
      expect(await recent.exists(), isTrue);
    });
  });

  test('cleanup of a folder that was deleted behind its back', () async {
    final folder = openFolder();
    await Directory(folder.directory).delete(recursive: true);

    await folder.removeExpired();
    await folder.removeDeadSessions();
    await folder.close();
  });

  group('removeDeadSessions', () {
    test('deletes what a crashed session left', () async {
      final folder = openFolder();
      final page = await createDeadSession('bbbbbbbb');

      await folder.removeDeadSessions();

      expect(await page.exists(), isFalse);
      expect(await Directory(join(root.path, 'bbbbbbbb')).exists(), isFalse);
      expect(await File(join(root.path, 'bbbbbbbb.lock')).exists(), isFalse);
    });

    test('deletes a session folder that has no lock file', () async {
      final folder = openFolder();
      final page = await create(join(root.path, 'cccccccc'), 'page-0001.png');

      await folder.removeDeadSessions();

      expect(await page.exists(), isFalse);
      expect(await Directory(join(root.path, 'cccccccc')).exists(), isFalse);
      expect(await File(join(root.path, 'cccccccc.lock')).exists(), isFalse);
    });

    test('deletes a lock file that has no folder', () async {
      final folder = openFolder();
      final lock = File(join(root.path, 'dddddddd.lock'));
      await lock.create();

      await folder.removeDeadSessions();

      expect(await lock.exists(), isFalse);
    });

    test('leaves a running session alone', () async {
      final folder = openFolder();
      final other = openFolder();
      final theirs = await create(
        other.directory,
        'page-0001.png',
        age: const Duration(days: 3),
      );
      final own = await create(folder.directory, 'page-0001.png');

      await folder.removeDeadSessions();

      expect(await theirs.exists(), isTrue);
      expect(await own.exists(), isTrue);
      expect(other.isOpen, isTrue);
    });

    test('leaves alone what is not a session', () async {
      final folder = openFolder();
      final file = await create(root.path, 'notes.txt');
      final inFolder = await create(join(root.path, 'archive'), 'scan.png');
      final lookalike = await create(root.path, 'eeeeeeee.lock.bak');

      await folder.removeDeadSessions();

      expect(await file.exists(), isTrue);
      expect(await inFolder.exists(), isTrue);
      expect(await lookalike.exists(), isTrue);
    });

    test('keeps a page that is in use and finishes later', () async {
      final folder = openFolder();
      final file = await createDeadSession('bbbbbbbb');
      final sessionFolder = Directory(join(root.path, 'bbbbbbbb'));

      await pageFor(file).withFile((_) async {
        await folder.removeDeadSessions();
        expect(await file.exists(), isTrue);
      });
      await folder.removeDeadSessions();

      expect(await sessionFolder.exists(), isFalse);
      expect(await File(join(root.path, 'bbbbbbbb.lock')).exists(), isFalse);
    });

    test('a missing root is nothing to clean', () async {
      final folder = ScanFolder(root: join(root.path, 'missing'));

      await folder.removeDeadSessions();
      await folder.removeExpired();
    });
  });

  group('close', () {
    test('deletes the folder with its pages and the lock file', () async {
      final folder = openFolder(sessionId: 'aaaaaaaa');
      final page = await create(folder.directory, 'page-0001.png');

      await folder.close();

      expect(await page.exists(), isFalse);
      expect(await Directory(folder.directory).exists(), isFalse);
      expect(await File(join(root.path, 'aaaaaaaa.lock')).exists(), isFalse);
      expect(folder.isOpen, isFalse);
    });

    test('keeps the lock while a page is in use and finishes after', () async {
      final folder = openFolder(sessionId: 'aaaaaaaa');
      final inUse = await create(folder.directory, 'page-0001.png');
      final notTaken = await create(folder.directory, 'page-0002.png');

      await pageFor(inUse).withFile((_) async {
        await folder.close();

        expect(await notTaken.exists(), isFalse);
        expect(await inUse.exists(), isTrue);
        // The lock is all another process sees; while it is held, none of
        // them takes the session for dead and deletes the file.
        expect(
          () => ScanFolder(root: root.path, sessionId: 'aaaaaaaa').open(),
          throwsA(isA<FileSystemException>()),
        );
      });
      await closeFinished('aaaaaaaa');

      expect(await inUse.exists(), isFalse);
      expect(await Directory(folder.directory).exists(), isFalse);
      expect(await File(join(root.path, 'aaaaaaaa.lock')).exists(), isFalse);
    });

    test('frees the session name', () async {
      final folder = openFolder(sessionId: 'aaaaaaaa');
      await folder.close();

      final again = openFolder(sessionId: 'aaaaaaaa');

      expect(again.isOpen, isTrue);
    });
  });
}
