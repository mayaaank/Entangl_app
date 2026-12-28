import 'package:flutter/material.dart';
import '../../core/theme/entangl_colors.dart';

class TactileConnector extends StatelessWidget {
  final double height;

  const TactileConnector({super.key, this.height = 32});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: height,
      child: Center(
        child: SizedBox(
          width: 8,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(width: 1.5, color: palette.outline),
              Align(
                alignment: Alignment.topCenter,
                child: _node(palette),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: _node(palette),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _node(EntanglColors palette) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        color: palette.surface,
        shape: BoxShape.circle,
        border: Border.all(color: palette.outline, width: 1.5),
      ),
    );
  }
}
