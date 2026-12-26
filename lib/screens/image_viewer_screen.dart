import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/file_item.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/file_actions.dart';
import '../l10n/strings.dart';

/// Swipeable, zoomable image viewer.
class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({super.key, required this.images, this.initialIndex = 0});

  final List<FileItem> images;
  final int initialIndex;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  late final PageController _pager = PageController(initialPage: widget.initialIndex);
  late List<FileItem> _images = List.of(widget.images);
  late int _index = widget.initialIndex;
  bool _chrome = true;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  FileItem get _current => _images[_index];

  Future<void> _delete() async {
    final ok = await FileActions.delete(context, [_current.path]);
    if (!ok || !mounted) return;
    setState(() {
      _images = List.of(_images)..removeAt(_index);
      if (_index >= _images.length) _index = _images.length - 1;
    });
    if (_images.isEmpty) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (_images.isEmpty) return const Scaffold();
    return Scaffold(
      backgroundColor: const Color(0xFF17112F),
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _chrome = !_chrome),
            child: PageView.builder(
              controller: _pager,
              itemCount: _images.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, i) => InteractiveViewer(
                minScale: 1,
                maxScale: 6,
                child: Center(
                  child: Image.file(
                    File(_images[i].path),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.white54, size: 80),
                  ),
                ),
              ),
            ),
          ),
          AnimatedOpacity(
            opacity: _chrome ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !_chrome,
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          ClayIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).pop()),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ClayContainer(
                              radius: 18,
                              depth: 0.5,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _current.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    tr('${_index + 1} / ${_images.length} · ${formatBytes(_current.size)}'),
                                    style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    ClayContainer(
                      margin: const EdgeInsets.all(16),
                      radius: 26,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          ClayIconButton(
                            icon: Icons.share_rounded,
                            iconColor: ClayColors.pink,
                            tooltip: tr('Share'),
                            onTap: () => FileActions.share(context, [_current.path]),
                          ),
                          ClayIconButton(
                            icon: Icons.open_in_new_rounded,
                            iconColor: ClayColors.blue,
                            tooltip: tr('Open with'),
                            onTap: () => FileActions.openExternal(context, _current.path),
                          ),
                          ClayIconButton(
                            icon: Icons.info_rounded,
                            iconColor: ClayColors.slate,
                            tooltip: tr('Details'),
                            onTap: () => FileActions.details(context, _current),
                          ),
                          ClayIconButton(
                            icon: Icons.delete_rounded,
                            iconColor: ClayColors.danger,
                            tooltip: tr('Delete'),
                            onTap: _delete,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
