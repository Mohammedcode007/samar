import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';

/// A small bar at the top while the connection is lost. Everything else keeps working: what was
/// loaded stays on screen, and messages wait in the outbox until the connection is back.
class ConnectionBar extends ConsumerStatefulWidget {
  const ConnectionBar({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<ConnectionBar> createState() => _ConnectionBarState();
}

class _ConnectionBarState extends ConsumerState<ConnectionBar> {
  late final SocketService _socket = ref.read(socketProvider);
  Timer? _wait;
  bool _show = false, _back = false;

  @override
  void initState() {
    super.initState();
    _socket.connected.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    _socket.connected.removeListener(_changed);
    _wait?.cancel();
    super.dispose();
  }

  void _changed() {
    _wait?.cancel();
    if (_socket.connected.value) {
      if (_show) {
        // A moment of "connected" before the bar goes away.
        setState(() => _back = true);
        _wait = Timer(const Duration(milliseconds: 1400), () {
          if (mounted) setState(() => _show = _back = false);
        });
      }
      return;
    }
    // Short drops (switching networks, coming back to the app) do not flash the bar.
    _wait = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      final lost = !_socket.connected.value && _socket.wanted;
      if (lost != _show || _back) {
        setState(() {
          _show = lost;
          _back = false;
        });
      }
      if (!lost && !_socket.connected.value)
        _changed(); // not signed in yet: look again later
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final top = MediaQuery.paddingOf(context).top;
    final colors = context.colors;
    final tone = _back ? const Color(0xFF2E9E6A) : const Color(0xFF3A3F4B);
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: top + 6,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !_show,
            child: AnimatedSlide(
              offset: _show ? Offset.zero : const Offset(0, -2),
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutBack,
              child: AnimatedOpacity(
                opacity: _show ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                child: Center(
                  child: Material(
                    color: Colors.transparent,
                    child: GestureDetector(
                      onTap: _back ? null : _socket.nudge,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: tone.withValues(alpha: .94),
                          borderRadius: BorderRadius.circular(40),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .18),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_back)
                              const Icon(
                                Icons.wifi_rounded,
                                size: 15,
                                color: Colors.white,
                              )
                            else
                              SizedBox.square(
                                dimension: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: colors.warm,
                                ),
                              ),
                            const SizedBox(width: 8),
                            Text(
                              s(_back ? 'connectedAgain' : 'reconnecting'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (!_back) ...[
                              const SizedBox(width: 8),
                              Text(
                                s('retryNow'),
                                style: TextStyle(
                                  color: colors.warm,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
