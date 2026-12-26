import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

void main() {
  test('has defaults that suit an installed application', () {
    final options = PaperIoOptions();

    expect(options.pageLifetime, const Duration(hours: 24));
    expect(options.idleTimeout, const Duration(minutes: 5));
    expect(options.logFile, isNull);
    expect(options.hostExecutable, isNull);
    expect(options.hostArguments, isEmpty);
  });

  test('the page lifetime must be more than zero', () {
    for (final lifetime in [Duration.zero, const Duration(seconds: -1)]) {
      expect(
        () => PaperIoOptions(pageLifetime: lifetime),
        throwsArgumentError,
        reason: '$lifetime',
      );
    }
    expect(
      PaperIoOptions(pageLifetime: const Duration(minutes: 10)).pageLifetime,
      const Duration(minutes: 10),
    );
  });

  test('the idle timeout must not be below zero', () {
    expect(
      () => PaperIoOptions(idleTimeout: const Duration(milliseconds: -1)),
      throwsArgumentError,
    );
    // Zero keeps the helper program running.
    expect(
      PaperIoOptions(idleTimeout: Duration.zero).idleTimeout,
      Duration.zero,
    );
  });

  test('keeps an unmodifiable copy of hostArguments', () {
    final arguments = ['--engine=virtual'];
    final options = PaperIoOptions(hostArguments: arguments);

    arguments.add('--extra');

    expect(options.hostArguments, ['--engine=virtual']);
    expect(() => options.hostArguments.add('--more'), throwsUnsupportedError);
    expect(
      () => PaperIoOptions().hostArguments.add('x'),
      throwsUnsupportedError,
    );
  });
}
