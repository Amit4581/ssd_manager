// App text in English (default) and Hindi.
//
// Every visible string goes through [tr]. The English text is the key, so a
// missing translation simply shows English.

import 'package:material_ui/material_ui.dart';

import 'hi.dart';

class Lang {
  /// 'en' or 'hi'.
  static String code = 'en';

  static const options = {'en': 'English', 'hi': 'हिन्दी'};
}

String tr(String en) {
  if (Lang.code != 'hi') return en;
  final exact = hiStrings[en];
  if (exact != null) return exact;
  for (final (re, out) in hiPatterns) {
    final m = re.firstMatch(en);
    if (m != null && m.start == 0 && m.end == en.length) {
      return out.replaceAllMapped(RegExp(r'\$(\d)'), (g) => tr(m.group(int.parse(g.group(1)!)) ?? ''));
    }
  }
  return en;
}

/// Rebuild every widget so text picks up a new language without leaving the
/// current screen.
void rebuildAllText(BuildContext context) {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  (context as Element).visitChildren(mark);
}
