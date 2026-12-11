import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/video/video_model.dart';
import '../../providers/video_settings_provider.dart';
import 'mx_video_page.dart';

/// Full-screen vertical playlist used by every grid/list entry point.
/// A single active page owns playback; adjacent pages remain inert.
class VideoPlaylistViewer extends StatefulWidget {
  final List<VideoModel> videos;
  final int initialIndex;

  const VideoPlaylistViewer({
    super.key,
    required this.videos,
    this.initialIndex = 0,
  });

  @override
  State<VideoPlaylistViewer> createState() => _VideoPlaylistViewerState();
}

class _VideoPlaylistViewerState extends State<VideoPlaylistViewer> {
  late final PageController _controller;
  late int _activeIndex;
  bool _scrolling = false;
  bool _landscapeMode = false;

  Future<void> _toggleLandscapeMode() async {
    _landscapeMode = !_landscapeMode;
    if (_landscapeMode) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _activeIndex = widget.videos.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.videos.length - 1).toInt();
    _controller = PageController(initialPage: _activeIndex);
  }

  @override
  void dispose() {
    if (_landscapeMode) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.videos.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text('لا توجد فيديوهات', style: TextStyle(color: Colors.white)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth != 0) return false;
              if (notification is ScrollStartNotification && !_scrolling) {
                setState(() => _scrolling = true);
              } else if (notification is ScrollEndNotification) {
                final page = _controller.hasClients
                    ? (_controller.page?.round() ?? _activeIndex)
                    : _activeIndex;
                setState(() {
                  _activeIndex = page.clamp(0, widget.videos.length - 1).toInt();
                  _scrolling = false;
                });
              }
              return false;
            },
            child: PageView.builder(
              controller: _controller,
              scrollDirection: Axis.vertical,
              physics: const PageScrollPhysics(),
              allowImplicitScrolling: false,
              itemCount: widget.videos.length,
              onPageChanged: (index) {
                if (!_scrolling) setState(() => _activeIndex = index);
              },
              itemBuilder: (context, index) => MxVideoPage(
                key: ValueKey(widget.videos[index].id),
                video: widget.videos[index],
                isActive: !_scrolling && index == _activeIndex,
                showSocialOverlay: true,
                onCompleted:
                    context.read<VideoSettingsProvider>().autoNext &&
                            index + 1 < widget.videos.length
                        ? () {
                            if (_controller.hasClients) {
                              _controller.animateToPage(
                                index + 1,
                                duration: const Duration(milliseconds: 280),
                                curve: Curves.easeOutCubic,
                              );
                            }
                          }
                        : null,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            right: 54,
            child: IconButton(
              tooltip: _landscapeMode
                  ? 'العودة للوضع العمودي'
                  : 'عرض الفيديو أفقياً',
              onPressed: _toggleLandscapeMode,
              icon: Icon(
                _landscapeMode
                    ? Icons.fullscreen_exit_rounded
                    : Icons.screen_rotation_rounded,
                color: Colors.white,
                size: 28,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
