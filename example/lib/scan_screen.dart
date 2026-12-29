import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:paper_io/paper_io.dart';

import 'preview_storage.dart';
import 'scan_preview.dart';
import 'scan_samples.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.paperIo});

  final PaperIo? paperIo;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

enum _Activity { ready, findingScanners, scanning, cancelling }

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  static const _hostExecutable = String.fromEnvironment(
    'PAPER_IO_HOST_EXECUTABLE',
  );

  /// A file that describes virtual scanners. The helper program then lists
  /// them after the scanners of this computer, so the example can be tried
  /// without a scanner.
  static const _virtualScenario = String.fromEnvironment(
    'PAPER_IO_VIRTUAL_SCENARIO',
  );

  /// How the id of every scanner in `virtual_scenario.json` begins.
  static const _virtualIdPrefix = 'virtual-';

  late final PaperIo _paperIo;
  late final Future<PreviewStorage> _previews;
  List<ScannerDevice> _devices = [];
  ScannerDevice? _device;
  ColorMode _colorMode = ColorMode.grayscale;
  _Activity _activity = _Activity.ready;
  String _status = 'Finding scanners…';
  bool _statusIsError = false;

  Future<void>? _scanTask;

  /// The scan that runs, from the moment the scanner accepted it.
  ScanJob? _job;
  Future<void>? _closing;
  final List<PreviewPage> _pages = [];
  int _selectedPage = 0;

  bool get _busy => _activity != _Activity.ready || _closing != null;
  bool get _scanning =>
      _activity == _Activity.scanning || _activity == _Activity.cancelling;
  bool get _open => mounted && _closing == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _paperIo =
        widget.paperIo ??
        PaperIo(
          options: PaperIoOptions(
            hostExecutable: _hostExecutable.isEmpty ? null : _hostExecutable,
            hostArguments: [
              if (_virtualScenario.isNotEmpty) ...[
                '--engine=naps2+virtual',
                '--virtual-scenario=$_virtualScenario',
              ],
            ],
          ),
        );
    // A failure is reported by the scan that needs the storage.
    _previews = PreviewStorage.open(
      Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'paper_io_example',
      ),
    )..ignore();
    unawaited(_refreshScanners());
  }

  Future<void> _refreshScanners() async {
    if (_busy) return;
    setState(() {
      _activity = _Activity.findingScanners;
      _status = 'Finding scanners…';
      _statusIsError = false;
    });

    try {
      final devices = await _paperIo.listDevices();
      if (!_open) return;
      final selected = _device;
      setState(() {
        _devices = devices;
        _device = devices
            .where(
              (device) =>
                  device.id == selected?.id &&
                  device.technology == selected?.technology,
            )
            .firstOrNull;
        _status = devices.isEmpty
            ? 'No scanners found. Connect a scanner and refresh the list.'
            : _device == null
            ? 'Choose a scanner to begin.'
            : 'Ready to scan.';
      });
    } on ScanException catch (error) {
      debugPrint(error.toString());
      if (!_open) return;
      setState(() {
        _devices = [];
        _device = null;
        _status = error.category == ScanErrorCategory.driverFailure
            ? 'Could not start or reach the scanner helper. Check the host '
                  'setup in the example README, then refresh.'
            : 'Could not load scanners. Refresh to try again.';
        _statusIsError = true;
      });
    } on StateError {
      // Closing the window ends a helper program that is still starting.
      if (_open) rethrow;
    } finally {
      if (_open) setState(() => _activity = _Activity.ready);
    }
  }

  void _selectScanner(ScannerDevice? device) {
    if (_busy) return;
    setState(() {
      _device = device;
      _status = 'Ready to scan.';
      _statusIsError = false;
    });
  }

  void _startScan() {
    final device = _device;
    if (_busy || device == null) return;
    setState(() {
      _activity = _Activity.scanning;
      _status = 'Preparing scanner…';
      _statusIsError = false;
      _pages.clear();
      _selectedPage = 0;
    });
    _scanTask = _scan(device);
  }

  Future<void> _scan(ScannerDevice device) async {
    var unreadablePages = 0;
    try {
      final previews = await _previews;
      await previews.clear();
      if (!_open) return;
      final capabilities = await _paperIo.getCapabilities(device);
      if (!_open) return;
      final settings = settingsForScanner(capabilities, _colorMode);
      final directory = await previews.createFolder();
      if (!_open) return;

      final job = await _paperIo.scan(
        device,
        settings: settings,
        output: ScanOutput(format: ImageFormat.png),
      );
      if (_open) {
        setState(() {
          _job = job;
          _status = 'Scanning…';
        });
      }

      await for (final page in job.pages) {
        if (!_open) {
          await page.discard();
          continue;
        }
        try {
          final destination =
              '${directory.path}${Platform.pathSeparator}page_${page.index}.png';
          // Keep the preview in our own folder before PaperIo deletes its file.
          final file = await page.withFile(
            (path) => File(path).copy(destination),
          );
          if (!_open) continue;
          setState(() => _pages.add(PreviewPage(page: page, file: file)));
        } on FileSystemException catch (error) {
          debugPrint(error.toString());
          unreadablePages++;
        } on StateError catch (error) {
          debugPrint(error.toString());
          unreadablePages++;
        }
      }

      if (!_open) return;
      setState(() {
        _status = unreadablePages > 0
            ? 'Scan finished. Could not open ${_pageCount(unreadablePages)}.'
            : _pages.isEmpty
            ? 'Scan finished without any pages.'
            : 'Scan complete. ${_pageCount(_pages.length)} scanned.';
        _statusIsError = unreadablePages > 0;
      });
    } on ScanException catch (error) {
      debugPrint(error.toString());
      if (!_open) return;
      final message = switch (error.category) {
        ScanErrorCategory.noPaper =>
          'The feeder is empty. Load paper and scan again.',
        ScanErrorCategory.paperJam =>
          'Paper jam. Clear the feeder and scan again.',
        ScanErrorCategory.deviceUnavailable =>
          'Scanner unavailable. Check the connection and refresh the list.',
        ScanErrorCategory.deviceBusy =>
          'The scanner is busy. Close other scanning apps and try again.',
        ScanErrorCategory.coverOpen => 'Close the scanner cover and try again.',
        ScanErrorCategory.warmingUp =>
          'The scanner is warming up. Try again shortly.',
        ScanErrorCategory.communication => 'The scanner connection was lost. Check the connection and try again.',
        ScanErrorCategory.unsupportedSetting =>
          'The scanner does not support the chosen scan settings.',
        ScanErrorCategory.driverFailure =>
          'The scanner driver stopped responding. Try again.',
        ScanErrorCategory.outOfResources =>
          'The scanner ran out of memory or disk space.',
        ScanErrorCategory.cancelled => 'Scan cancelled.',
        ScanErrorCategory.unknown =>
          'Scan failed. Check the scanner and try again.',
      };
      setState(() {
        _status = _pages.isEmpty
            ? message
            : '$message ${_pageCount(_pages.length)} available below.';
        _statusIsError = !error.isCancelled;
      });
    } on StateError {
      // Closing the window ends a helper program that is still starting.
      if (_open) rethrow;
    } on FileSystemException catch (error) {
      debugPrint(error.toString());
      if (!_open) return;
      setState(() {
        _status = 'Could not create temporary storage for the scan preview.';
        _statusIsError = true;
      });
    } finally {
      _job = null;
      if (_open) setState(() => _activity = _Activity.ready);
    }
  }

  /// Asks the scanner to stop. The scan then ends as cancelled, which
  /// [_scan] reports; the pages that came before stay in the preview.
  Future<void> _cancelScan() async {
    final job = _job;
    if (_activity != _Activity.scanning || job == null) return;
    setState(() {
      _activity = _Activity.cancelling;
      _status = 'Cancelling…';
    });
    await job.cancel();
  }

  String _label(ScannerDevice device) {
    final kind = device.id.startsWith(_virtualIdPrefix)
        ? 'virtual'
        : device.technology.name.toUpperCase();
    return '${device.name} ($kind)';
  }

  String _pageCount(int count) => '$count ${count == 1 ? 'page' : 'pages'}';

  Future<void> _closePreviews() async {
    try {
      final previews = await _previews;
      await previews.close();
    } on FileSystemException catch (error) {
      debugPrint(error.toString());
    }
  }

  Future<void> _closeScanner() async {
    try {
      await _paperIo.dispose();
    } finally {
      try {
        await _scanTask;
      } finally {
        await _closePreviews();
      }
    }
  }

  Future<void> _close() => _closing ??= _closeScanner();

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _close();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('paper_io example')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: min(384, constraints.maxWidth),
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Scanner',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<ScannerDevice>(
                          value: _device,
                          isExpanded: true,
                          hint: const Text('Select a scanner'),
                          items: _devices
                              .map(
                                (device) => DropdownMenuItem(
                                  value: device,
                                  child: Text(
                                    _label(device),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _busy ? null : _selectScanner,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: min(200, constraints.maxWidth),
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Color mode',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<ColorMode>(
                          value: _colorMode,
                          isExpanded: true,
                          items: const [
                            DropdownMenuItem(
                              value: ColorMode.color,
                              child: Text('Color'),
                            ),
                            DropdownMenuItem(
                              value: ColorMode.grayscale,
                              child: Text('Grayscale'),
                            ),
                            DropdownMenuItem(
                              value: ColorMode.blackAndWhite,
                              child: Text('Black and white'),
                            ),
                          ],
                          onChanged: _busy
                              ? null
                              : (mode) => setState(() => _colorMode = mode!),
                        ),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _refreshScanners,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh scanners'),
                  ),
                  FilledButton.icon(
                    onPressed: _busy || _device == null ? null : _startScan,
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: const Text('Scan'),
                  ),
                  if (_scanning)
                    OutlinedButton.icon(
                      onPressed: _activity == _Activity.scanning && _job != null
                          ? _cancelScan
                          : null,
                      icon: const Icon(Icons.close),
                      label: const Text('Cancel'),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Row(
              children: [
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _status,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: _statusIsError
                            ? colors.error
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
          Expanded(
            child: ScanPreview(
              pages: _pages,
              selectedPage: _selectedPage,
              onPageSelected: (index) => setState(() => _selectedPage = index),
            ),
          ),
        ],
      ),
    );
  }
}
