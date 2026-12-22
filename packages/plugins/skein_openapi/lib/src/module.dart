import 'dart:convert';

import 'package:skein/skein.dart';

import 'document.dart';

/// Skein module that exposes an OpenAPI 3.1 JSON specification and an optional
/// self-contained HTML documentation page (zero external CDN assets).
class SkeinOpenApiModule extends SkeinModule {
  /// Creates a [SkeinOpenApiModule].
  SkeinOpenApiModule({
    required this.document,
    this.specPath = '/openapi.json',
    this.docsPath = '/docs',
    this.enableDocsPage = true,
  }) {
    if (!specPath.startsWith('/')) {
      throw ArgumentError.value(specPath, 'specPath', 'Must start with "/".');
    }
    if (!docsPath.startsWith('/')) {
      throw ArgumentError.value(docsPath, 'docsPath', 'Must start with "/".');
    }
  }

  /// OpenAPI document to serve.
  final OpenApiDocument document;

  /// Route serving OpenAPI JSON (default `/openapi.json`).
  final String specPath;

  /// Route serving the HTML overview page (default `/docs`).
  final String docsPath;

  /// Whether to mount [docsPath].
  final bool enableDocsPage;

  @override
  String get name => 'skein_openapi';

  @override
  void register(Container container) {
    container.registerSingleton<OpenApiDocument>(document);
  }

  @override
  void boot(SkeinApp app) {
    app.router
        .get(specPath, (_) async => SkeinResponse.json(document.toJson()));
    if (enableDocsPage) {
      app.router.get(
        docsPath,
        (_) async => SkeinResponse.text(
          _renderHtml(document, specPath),
          headers: const {
            'content-type': 'text/html; charset=utf-8',
          },
        ),
      );
    }
  }

  static String _renderHtml(OpenApiDocument doc, String specPath) {
    const esc = HtmlEscape();
    final rows = StringBuffer();
    for (final op in doc.operations) {
      final tags = op.tags.map(esc.convert).join(', ');
      rows.writeln(
        '<tr>'
        '<td><code>${esc.convert(op.method.toUpperCase())}</code></td>'
        '<td><code>${esc.convert(op.path)}</code></td>'
        '<td>${esc.convert(op.summary)}</td>'
        '<td>$tags</td>'
        '</tr>',
      );
    }
    return '<!doctype html>'
        '<html lang="en"><head><meta charset="utf-8">'
        '<title>${esc.convert(doc.title)} (${esc.convert(doc.version)})</title>'
        '<style>body{font-family:system-ui,sans-serif;max-width:960px;margin:2rem auto;padding:0 1rem}'
        'table{width:100%;border-collapse:collapse}th,td{border:1px solid #ddd;padding:.5rem;text-align:left}</style>'
        '</head><body>'
        '<h1>${esc.convert(doc.title)} <small>${esc.convert(doc.version)}</small></h1>'
        '<p>Raw OpenAPI 3.1 JSON: <a href="${esc.convert(specPath)}">${esc.convert(specPath)}</a></p>'
        '<table><thead><tr><th>Method</th><th>Path</th><th>Summary</th><th>Tags</th></tr></thead>'
        '<tbody>$rows</tbody></table>'
        '</body></html>';
  }
}
