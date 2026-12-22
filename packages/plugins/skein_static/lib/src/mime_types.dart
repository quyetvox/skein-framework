/// Safe, fixed extension-to-MIME-type lookup for static assets.
///
/// Unknown extensions fall back to `application/octet-stream` so browsers do
/// not execute unexpected content types (especially combined with Skein's
/// default `x-content-type-options: nosniff` header).
const Map<String, String> defaultMimeTypes = {
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.pdf': 'application/pdf',
  '.wasm': 'application/wasm',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
};

/// Resolves a `Content-Type` header value for [path].
String mimeTypeForPath(
  String path, {
  Map<String, String> overrides = const {},
}) {
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf(RegExp(r'[\\/]'));
  if (dot <= slash || dot == -1) {
    return 'application/octet-stream';
  }
  final ext = path.substring(dot).toLowerCase();
  return overrides[ext] ?? defaultMimeTypes[ext] ?? 'application/octet-stream';
}
