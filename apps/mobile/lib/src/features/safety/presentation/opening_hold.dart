import 'package:flutter/widgets.dart';

/// Keeps a dialog's yes off while it opens and for [hold] after, so the
/// second tap of a double tap on the button that opened it, which can land
/// where the yes now is, decides nothing. Dialogs take taps from their first
/// frame. [builder] gets whether the yes may be on yet.
///
/// The hold runs on a ticker, so a test that settles waits it out.
class OpeningHold extends StatefulWidget {
  const OpeningHold({super.key, required this.builder});

  /// After the dialog has finished opening: longer than the gap of a slow
  /// double tap.
  static const hold = Duration(milliseconds: 500);

  final Widget Function(BuildContext context, bool armed) builder;

  @override
  State<OpeningHold> createState() => _OpeningHoldState();
}

class _OpeningHoldState extends State<OpeningHold> with SingleTickerProviderStateMixin {
  late final AnimationController _hold = AnimationController(vsync: this, duration: OpeningHold.hold)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() {});
    });
  Animation<double>? _opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final opening = ModalRoute.of(context)?.animation;
    if (identical(opening, _opening)) return;
    _opening?.removeStatusListener(_onOpening);
    _opening = opening;
    if (opening == null || opening.status == AnimationStatus.completed) {
      _startHold();
    } else {
      opening.addStatusListener(_onOpening);
    }
  }

  void _onOpening(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _opening?.removeStatusListener(_onOpening);
    _startHold();
  }

  void _startHold() {
    if (_hold.isAnimating || _hold.isCompleted) return;
    _hold.forward();
  }

  @override
  void dispose() {
    _opening?.removeStatusListener(_onOpening);
    _hold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _hold.isCompleted);
}
