import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';

class OrderPdfPreviewButton extends StatelessWidget {
  const OrderPdfPreviewButton({
    super.key,
    required this.fileName,
    required this.pdf,
    required this.readSelectedPages,
    this.enabled = true,
  });

  final String fileName;
  final Uint8List pdf;
  final List<int>? Function() readSelectedPages;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      onPressed: enabled
          ? () {
              FocusScope.of(context).unfocus();
              showOrderPdfPreview(
                context,
                fileName: fileName,
                openDocument: () => PdfDocument.openData(pdf),
                selectedPages: readSelectedPages(),
              );
            }
          : null,
      icon: const Icon(Icons.visibility_outlined),
      label: const Text('Preview PDF'),
    ),
  );
}

Future<void> showOrderPdfPreview(
  BuildContext context, {
  required String fileName,
  required Future<PdfDocument> Function() openDocument,
  List<int>? selectedPages,
}) async {
  final document = Future.sync(openDocument).then<PdfDocument?>(
    (value) => value,
    onError: (Object _, StackTrace _) => null,
  );
  final route = MaterialPageRoute<void>(
    builder: (_) => FutureBuilder<PdfDocument?>(
      future: document,
      builder: (context, snapshot) {
        if (snapshot.data case final pdf? when pdf.pagesCount > 0) {
          return _PdfPreview(
            fileName: fileName,
            document: pdf,
            selectedPages: selectedPages,
          );
        }
        return Scaffold(
          appBar: _fileAppBar(fileName),
          body: snapshot.connectionState == ConnectionState.done
              ? _previewError
              : const Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Loading PDF',
                  ),
                ),
        );
      },
    ),
  );
  try {
    await Navigator.of(context).push(route);
    await route.completed;
  } finally {
    final opened = await document;
    await opened?.close();
  }
}

AppBar _fileAppBar(String fileName) =>
    AppBar(title: Text(fileName, maxLines: 1, overflow: TextOverflow.ellipsis));

const _previewError = Center(
  child: Padding(
    padding: EdgeInsets.all(20),
    child: Text(
      'This PDF could not be displayed.',
      textAlign: TextAlign.center,
    ),
  ),
);

class _PdfPreview extends StatefulWidget {
  const _PdfPreview({
    required this.fileName,
    required this.document,
    required this.selectedPages,
  });

  final String fileName;
  final PdfDocument document;
  final List<int>? selectedPages;

  @override
  State<_PdfPreview> createState() => _PdfPreviewState();
}

class _PdfPreviewState extends State<_PdfPreview> {
  bool get _hasSubset {
    final pages = widget.selectedPages;
    return pages != null &&
        pages.isNotEmpty &&
        pages.length < widget.document.pagesCount;
  }

  late bool _selectedOnly = _hasSubset;
  late int _page = _selectedOnly ? widget.selectedPages!.first : 1;
  late final _controller = PdfController(
    document: Future.value(widget.document),
    initialPage: _page,
  );
  bool _ready = false;

  static Future<PdfPageImage?> _renderPage(PdfPage page) {
    final scale = math.min(2.0, 1600 / math.max(page.width, page.height));
    return page.render(
      width: math.max(1.0, page.width * scale),
      height: math.max(1.0, page.height * scale),
      format: PdfPageImageFormat.jpeg,
      backgroundColor: '#ffffff',
    );
  }

  void _jumpToPage(int page) {
    if (page == _page) return;
    _controller.jumpToPage(page);
    setState(() => _page = page);
  }

  void _showSelectedPages(bool selected) {
    setState(() => _selectedOnly = selected);
    if (selected) {
      final pages = widget.selectedPages!;
      _jumpToPage(
        pages.firstWhere((page) => page >= _page, orElse: () => pages.last),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = widget.document.pagesCount;
    final pages = widget.selectedPages;
    final index = _selectedOnly ? pages!.indexOf(_page) : _page - 1;
    final pageLimit = _selectedOnly ? pages!.length : count;
    return Scaffold(
      appBar: _fileAppBar(widget.fileName),
      body: Column(
        children: [
          if (_hasSubset)
            FilterChip(
              label: const Text('Selected pages'),
              selected: _selectedOnly,
              onSelected: _ready ? _showSelectedPages : null,
            ),
          Expanded(
            child: PdfView(
              controller: _controller,
              renderer: _renderPage,
              backgroundDecoration: BoxDecoration(
                color: colors.surfaceContainerLow,
              ),
              physics: _selectedOnly
                  ? const NeverScrollableScrollPhysics()
                  : null,
              onDocumentLoaded: (_) {
                if (mounted) setState(() => _ready = true);
              },
              onPageChanged: (page) {
                if (mounted && _page != page) setState(() => _page = page);
              },
              builders: PdfViewBuilders<DefaultBuilderOptions>(
                options: const DefaultBuilderOptions(),
                documentLoaderBuilder: (_) => const Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Loading PDF',
                  ),
                ),
                pageLoaderBuilder: (_) => const Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Loading page',
                  ),
                ),
                errorBuilder: (_, _) => _previewError,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (count > 1)
                IconButton(
                  tooltip: _selectedOnly
                      ? 'Previous selected page'
                      : 'Previous page',
                  onPressed: _ready && index > 0
                      ? () => _jumpToPage(
                          _selectedOnly ? pages![index - 1] : _page - 1,
                        )
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
              Flexible(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Page $_page of $count',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (pages != null)
                        Text(
                          pages.contains(_page)
                              ? 'Selected for print'
                              : 'Skipped in this order',
                          textAlign: TextAlign.center,
                        ),
                    ],
                  ),
                ),
              ),
              if (count > 1)
                IconButton(
                  tooltip: _selectedOnly ? 'Next selected page' : 'Next page',
                  onPressed: _ready && index >= 0 && index < pageLimit - 1
                      ? () => _jumpToPage(
                          _selectedOnly ? pages![index + 1] : _page + 1,
                        )
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
