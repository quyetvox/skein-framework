import 'dart:typed_data';

bool _hasControlChars(String value) {
  for (var i = 0; i < value.length; i++) {
    final code = value.codeUnitAt(i);
    if (code <= 0x1f || code == 0x7f) {
      return true;
    }
  }
  return false;
}

/// Validated email address with optional display name.
class MailAddress {
  /// Creates a [MailAddress].
  ///
  /// Rejects control characters (CR/LF/NUL) to prevent MIME header injection.
  MailAddress(this.address, {this.name}) {
    final trimmed = address.trim();
    if (trimmed.isEmpty || _hasControlChars(address)) {
      throw ArgumentError.value(
        address,
        'address',
        'Email address must not be empty or contain control characters.',
      );
    }
    final atIndex = trimmed.indexOf('@');
    if (atIndex <= 0 ||
        atIndex != trimmed.lastIndexOf('@') ||
        atIndex >= trimmed.length - 1 ||
        trimmed.contains(' ') ||
        trimmed.contains('\t')) {
      throw ArgumentError.value(
        address,
        'address',
        'Email address is not in a valid local@domain format.',
      );
    }
    if (name != null && _hasControlChars(name!)) {
      throw ArgumentError.value(
        name,
        'name',
        'Display name must not contain control characters.',
      );
    }
  }

  /// Raw email address (`user@example.com`).
  final String address;

  /// Optional human-readable display name.
  final String? name;

  /// Formats the address for display without leaking unvalidated characters.
  @override
  String toString() =>
      name == null || name!.isEmpty ? address : '$name <$address>';
}

/// Immutable binary email attachment.
class MailAttachment {
  /// Creates a [MailAttachment].
  MailAttachment({
    required this.filename,
    required List<int> bytes,
    this.contentType = 'application/octet-stream',
  }) : bytes = Uint8List.fromList(bytes) {
    if (filename.trim().isEmpty || _hasControlChars(filename)) {
      throw ArgumentError.value(
        filename,
        'filename',
        'Filename must not be empty or contain control characters.',
      );
    }
    if (contentType.trim().isEmpty || _hasControlChars(contentType)) {
      throw ArgumentError.value(
        contentType,
        'contentType',
        'Content-Type must not be empty or contain control characters.',
      );
    }
  }

  /// Attachment filename.
  final String filename;

  /// Attachment MIME content type.
  final String contentType;

  /// Raw attachment bytes.
  final Uint8List bytes;
}

/// Immutable transactional email message.
class MailMessage {
  /// Creates a [MailMessage] and enforces header-injection invariants.
  MailMessage({
    required this.from,
    required List<MailAddress> to,
    required this.subject,
    this.text,
    this.html,
    List<MailAddress> cc = const [],
    List<MailAddress> bcc = const [],
    this.replyTo,
    List<MailAttachment> attachments = const [],
    Map<String, String> headers = const {},
  })  : to = List.unmodifiable(to),
        cc = List.unmodifiable(cc),
        bcc = List.unmodifiable(bcc),
        attachments = List.unmodifiable(attachments),
        headers = Map.unmodifiable(headers) {
    if (this.to.isEmpty) {
      throw ArgumentError.value(
          to, 'to', 'At least one recipient is required.');
    }
    if (_hasControlChars(subject)) {
      throw ArgumentError.value(
        subject,
        'subject',
        'Subject must not contain CR/LF or control characters.',
      );
    }
    if ((text == null || text!.isEmpty) && (html == null || html!.isEmpty)) {
      throw ArgumentError(
        'MailMessage must provide at least a non-empty text or html body.',
      );
    }
    for (final entry in this.headers.entries) {
      if (entry.key.trim().isEmpty ||
          _hasControlChars(entry.key) ||
          _hasControlChars(entry.value)) {
        throw ArgumentError(
          'Custom email header "${entry.key}" must not be empty or contain control characters.',
        );
      }
    }
  }

  /// Sender address.
  final MailAddress from;

  /// Primary recipient list.
  final List<MailAddress> to;

  /// Carbon-copy recipient list.
  final List<MailAddress> cc;

  /// Blind carbon-copy recipient list.
  final List<MailAddress> bcc;

  /// Optional reply-to address.
  final MailAddress? replyTo;

  /// Email subject line (guaranteed free of CR/LF/control chars).
  final String subject;

  /// Optional plain-text body.
  final String? text;

  /// Optional HTML body.
  final String? html;

  /// Optional file attachments.
  final List<MailAttachment> attachments;

  /// Optional extra MIME headers (guaranteed free of CR/LF/control chars).
  final Map<String, String> headers;

  /// Total recipient count across `to`, `cc`, and `bcc`.
  int get recipientCount => to.length + cc.length + bcc.length;

  /// Combined attachment size in bytes.
  int get totalAttachmentBytes {
    var total = 0;
    for (final a in attachments) {
      total += a.bytes.length;
    }
    return total;
  }
}
