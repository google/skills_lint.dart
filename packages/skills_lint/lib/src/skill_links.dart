// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'feature/markdown/markdown_links.dart';
import 'models/skill_context.dart';
import 'models/skill_frontmatter.dart';
import 'models/source_region.dart';

/// The links and images in the Markdown body of [context], after any YAML
/// frontmatter, each classified once as absolute, external or relative.
///
/// Spans are in [SkillContext.rawContent].
List<SkillLink> bodyLinksOf(SkillContext context) {
  final String rawContent = context.rawContent;
  final int bodyStart = SkillFrontmatter.find(rawContent)?.bodyOffset ?? 0;
  return [
    for (final MarkdownLink link in markdownLinksIn(rawContent, start: bodyStart))
      SkillLink.of(link),
  ];
}

/// A link in `SKILL.md`, classified by what it points to.
///
/// Rules switch on the subtype, so no rule reads Markdown escapes or Windows
/// path forms itself.
@immutable
sealed class SkillLink {
  const SkillLink(this.link);

  /// The link classified from its destination as written and as decoded, so
  /// an escape such as the `\_` in `C:\_dir\file.md` cannot hide an absolute
  /// path.
  factory SkillLink.of(MarkdownLink link) {
    final String written = link.destination.written;
    final String decoded = link.target;
    if (isAbsoluteLink(written) || isAbsoluteLink(decoded)) {
      return AbsoluteSkillLink(link);
    }
    if (isUrlOrAnchor(decoded)) {
      return ExternalSkillLink(link);
    }
    final String decodedFilePath = linkFilePath(decoded);
    return RelativeSkillLink(
      link,
      filePath: p.posix.normalize(decodedFilePath),
      decodedFilePath: decodedFilePath,
    );
  }

  /// The Markdown link.
  final MarkdownLink link;

  /// The destination as the author wrote it, which is the ignore subject.
  String get written => link.destination.written;

  /// Where the link is, for diagnostics.
  SourceRegion get region => link.region;
}

/// A link to an absolute file system path, such as `/docs/a.md` or
/// `C:\docs\a.md`.
final class AbsoluteSkillLink extends SkillLink {
  const AbsoluteSkillLink(super.link);

  /// The paths the link can name: decoded first, then as written, without
  /// repeats.
  List<String> get candidatePaths => {link.target, written}.toList();
}

/// A link to a URL with a scheme, an anchor, or the current file.
final class ExternalSkillLink extends SkillLink {
  const ExternalSkillLink(super.link);
}

/// A link to a path relative to `SKILL.md`.
final class RelativeSkillLink extends SkillLink {
  const RelativeSkillLink(super.link, {required this.filePath, required this.decodedFilePath});

  /// The relative file path, with `/` separators, escapes decoded, and `.`
  /// and `..` segments normalized.
  final String filePath;

  /// The decoded relative file path with `.` and `..` segments intact, so
  /// symlink resolution can evaluate each segment in order.
  final String decodedFilePath;
}

/// Whether the link target [path] is an empty self-link, a URL with a scheme
/// (such as `https:` or `mailto:`), or an anchor in the current file.
bool isUrlOrAnchor(String path) {
  if (path.isEmpty) {
    return true;
  }
  final Uri? uri = Uri.tryParse(path);
  return uri != null && (uri.hasScheme || path.startsWith('#'));
}

/// Whether the link target [path] is an absolute path on any platform.
bool isAbsoluteLink(String path) => p.isAbsolute(path) || p.windows.isAbsolute(path);

/// The file path that the link target [path] points to, with percent escapes
/// decoded and `.` and `..` segments intact.
///
/// A [path] that is not a valid URI, whose escapes are not valid UTF-8, such
/// as `%E9`, or that decodes to an absolute path or to one with a NUL, is
/// returned as written.
String linkFilePath(String path) {
  if (Uri.tryParse(path) == null) {
    return path;
  }
  // Uri.tryParse collapses `<dir>/..` in `uri.path` per RFC 3986, which would
  // hide a symlink before `..`. Strip query/fragment and decode each segment
  // through Uri(path:) so dot segments stay intact while invalid `%`
  // sequences escape to `%25` as Uri.tryParse does.
  final int end = path.indexOf(RegExp(r'[?#]'));
  final String rawPath = end == -1 ? path : path.substring(0, end);
  final String decoded;
  try {
    decoded = rawPath
        .split(RegExp(r'[/\\]'))
        .map(
          (String segment) => segment == '.' || segment == '..'
              ? segment
              : Uri.decodeComponent(Uri(path: segment).path),
        )
        .join('/');
  } on FormatException {
    // Uri(path:) turns a % that starts no escape into %25, so only invalid
    // UTF-8, such as %E9, makes decoding fail.
    return path;
  }
  // join would ignore the skill directory for an absolute path, and
  // File.existsSync ignores everything after a NUL.
  if (p.isAbsolute(decoded) || decoded.contains('\u0000')) {
    return path;
  }
  return decoded;
}
