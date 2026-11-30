import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Android 12+ scroll capture for Flutter's rendered transcript. Only the
/// visible message viewport is offered: never the composer, chips or header.
/// The capture starts at the oldest loaded message so the stitched image
/// reads oldest to newest, and at most one viewport image exists at a time.
class AndroidScrollCapture extends StatefulWidget {
  const AndroidScrollCapture({
    super.key,
    required this.child,
    required this.bottomInset,
    this.topInset = 0,
    required this.onActive,
    this.onStart,
    this.startAtOldest = false,
  });

  final Widget child;
  final double bottomInset;
  final double topInset;
  final ValueChanged<bool> onActive;

  /// Runs before the first frame is captured (the chat loads every older
  /// page here), so the image covers the whole conversation.
  final Future<void> Function()? onStart;

  /// True for a normal, oldest-first document: capture starts at the top.
  /// False for a reversed chat list: capture starts at the oldest end.
  final bool startAtOldest;

  @override
  State<AndroidScrollCapture> createState() => _AndroidScrollCaptureState();
}

class _AndroidScrollCaptureState extends State<AndroidScrollCapture> {
  static const _channel = MethodChannel('oc/scroll_capture');
  static final _targets = <_AndroidScrollCaptureState>[];
  static _AndroidScrollCaptureState? _active;
  final _boundary = GlobalKey();
  ScrollPosition? _position;
  double _origin = 0;
  double _restore = 0;
  double _sign = 1;
  Rect _region = Rect.zero;
  double _ratio = 1;
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_android) {
      _targets.add(this);
      _channel.setMethodCallHandler(_handle);
    }
  }

  static Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'search') {
      for (final target in _targets.reversed) {
        if (target.mounted &&
            ModalRoute.of(target.context)?.isCurrent == true) {
          final bounds = target._search();
          if (bounds != null) {
            _active = target;
            return bounds;
          }
        }
      }
      return null;
    }
    final active = _active;
    if (active == null || !active.mounted || active._position == null) {
      return null;
    }
    if (call.method == 'start') {
      final position = active._position!;
      active._restore = position.pixels;
      active.widget.onActive(true);
      await active.widget.onStart?.call();
      await WidgetsBinding.instance.endOfFrame;
      if (!active.mounted) return null;
      active._origin = active.widget.startAtOldest
          ? position.minScrollExtent
          : position.maxScrollExtent;
      position.jumpTo(active._origin);
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      return true;
    }
    if (call.method == 'capture') {
      return active._capture(Map<Object?, Object?>.from(call.arguments as Map));
    }
    if (call.method == 'end') {
      final position = active._position;
      if (position != null && position.hasPixels) {
        position.jumpTo(
          active._restore.clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
        await WidgetsBinding.instance.endOfFrame;
      }
      if (active.mounted) active.widget.onActive(false);
      _active = null;
    }
    return null;
  }

  Map<String, Object>? _search() {
    final box = _boundary.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || !box.hasSize) return null;
    ScrollPosition? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is ScrollableState) {
        final candidate = (element.state as ScrollableState).position;
        if (candidate.axis == Axis.vertical &&
            candidate.hasContentDimensions &&
            candidate.maxScrollExtent > candidate.minScrollExtent) {
          found = candidate;
          return;
        }
      }
      element.visitChildren(visit);
    }

    (_boundary.currentContext! as Element).visitChildren(visit);
    if (found == null) return null;
    _position = found;
    _sign = found!.axisDirection == AxisDirection.up ? -1 : 1;
    _ratio = MediaQuery.devicePixelRatioOf(context);
    _region = Rect.fromLTRB(
      0,
      widget.topInset,
      box.size.width,
      math.max(widget.topInset, box.size.height - widget.bottomInset),
    );
    if (_region.height < 1) return null;
    final origin = box.localToGlobal(Offset.zero);
    final global = _region.shift(origin);
    return {
      'left': (global.left * _ratio).ceil(),
      'top': (global.top * _ratio).ceil(),
      'right': (global.right * _ratio).floor(),
      'bottom': (global.bottom * _ratio).floor(),
    };
  }

  Future<Object?> _capture(Map<Object?, Object?> request) async {
    final position = _position;
    if (position == null || !mounted) return null;
    final top = (request['top'] as num).round();
    final requestedHeight = ((request['bottom'] as num) - top).round();
    final regionHeight = (_region.height * _ratio).floor();
    final height = math.min(requestedHeight, regionHeight);
    if (height <= 0) return null;
    final target = (_origin + _sign * top / _ratio).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    position.jumpTo(target);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    // Positioned lists may refine their extents in the frame after a jump.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final actualTop = ((position.pixels - _origin) * _sign * _ratio).round();
    if ((actualTop - top).abs() > 2) return null;
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || boundary.debugNeedsPaint) {
      return null;
    }
    final image = await boundary.toImage(pixelRatio: _ratio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null || !mounted) return null;
      return {
        'png': bytes.buffer.asUint8List(),
        'top': top,
        'bottom': top + height,
        'sourceTop': (_region.top * _ratio).round(),
        'width': (_region.width * _ratio).floor(),
      };
    } finally {
      image.dispose();
    }
  }

  @override
  void dispose() {
    _targets.remove(this);
    if (identical(_active, this)) _active = null;
    if (_targets.isEmpty && _android) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(key: _boundary, child: widget.child);
}
