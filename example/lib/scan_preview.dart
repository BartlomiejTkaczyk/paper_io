import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:paper_io/paper_io.dart';

class PreviewPage {
  const PreviewPage({required this.page, required this.file});

  final ScannedPage page;
  final File file;

  String get label => 'Page ${page.index + 1}';
}

class ScanPreview extends StatelessWidget {
  const ScanPreview({
    super.key,
    required this.pages,
    required this.selectedPage,
    required this.onPageSelected,
  });

  final List<PreviewPage> pages;
  final int selectedPage;
  final ValueChanged<int> onPageSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (pages.isEmpty) {
      return ColoredBox(
        color: colors.surfaceContainerLow,
        child: Center(
          child: Text(
            'Scanned pages will appear here.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ),
      );
    }

    final selected = pages[selectedPage];
    final preview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ColoredBox(
            color: colors.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: InteractiveViewer(
                key: ValueKey(selected.file.path),
                minScale: 1,
                maxScale: 4,
                child: Image.file(
                  selected.file,
                  fit: BoxFit.contain,
                  semanticLabel: selected.label,
                  cacheWidth: min(selected.page.width, 1600),
                  errorBuilder: (context, error, stackTrace) =>
                      const Center(child: Text('Could not display this page.')),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            '${selected.label}    '
            '${selected.page.width} × ${selected.page.height} px    '
            '${selected.page.dpiX.round()} × ${selected.page.dpiY.round()} dpi',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 620) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 56,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  scrollDirection: Axis.horizontal,
                  itemCount: pages.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(width: 8),
                  itemBuilder: (context, index) => Center(
                    child: ChoiceChip(
                      label: Text(pages[index].label),
                      selected: index == selectedPage,
                      onSelected: (_) => onPageSelected(index),
                    ),
                  ),
                ),
              ),
              Expanded(child: preview),
            ],
          );
        }
        return Row(
          children: [
            SizedBox(
              width: 168,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: pages.length,
                itemBuilder: (context, index) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.description_outlined),
                  title: Text(pages[index].label),
                  selected: index == selectedPage,
                  selectedTileColor: colors.secondaryContainer,
                  selectedColor: colors.onSecondaryContainer,
                  onTap: () => onPageSelected(index),
                ),
              ),
            ),
            VerticalDivider(width: 1, color: colors.outlineVariant),
            Expanded(child: preview),
          ],
        );
      },
    );
  }
}
