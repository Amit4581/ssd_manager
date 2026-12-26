import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ssd_manager/models/file_item.dart';
import 'package:ssd_manager/utils/format.dart';
import 'package:ssd_manager/widgets/clay.dart';

void main() {
  test('formatBytes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });

  test('kindForExtension', () {
    expect(kindForExtension('jpg'), FileKind.image);
    expect(kindForExtension('mp4'), FileKind.video);
    expect(kindForExtension('apk'), FileKind.apk);
    expect(kindForExtension('zip'), FileKind.archive);
    expect(kindForExtension('dart'), FileKind.code);
    expect(kindForExtension('xyz'), FileKind.other);
  });

  test('sortItems puts folders first', () {
    final now = DateTime.now();
    final items = [
      FileItem(path: '/a/b.txt', isDir: false, size: 10, modified: now),
      FileItem(path: '/a/zeta', isDir: true, size: 0, modified: now),
      FileItem(path: '/a/a.txt', isDir: false, size: 99, modified: now),
    ];
    sortItems(items, SortBy.name);
    expect(items.map((e) => e.name).toList(), ['zeta', 'a.txt', 'b.txt']);
    sortItems(items, SortBy.size, ascending: false, foldersFirst: false);
    expect(items.first.name, 'a.txt');
  });

  testWidgets('ClayButton responds to taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ClayButton(onTap: () => taps++, child: const Text('Tap me')),
        ),
      ),
    ));
    await tester.tap(find.text('Tap me'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
