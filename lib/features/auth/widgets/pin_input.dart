import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

/// A row of PIN boxes that fill in as digits are typed.
class PinInput extends StatelessWidget {
  final TextEditingController controller;
  final int length;
  final bool hasError;
  final bool autofocus;
  final ValueChanged<String> onChanged;

  const PinInput({
    super.key,
    required this.controller,
    required this.length,
    required this.onChanged,
    this.hasError = false,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => _PinBoxes(
            length: length,
            filled: value.text.length,
            hasError: hasError,
          ),
        ),
        // Invisible field on top of the boxes takes the taps
        // and keyboard input.
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            child: TextField(
              controller: controller,
              autofocus: autofocus,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              showCursor: false,
              enableInteractiveSelection: false,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(length),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _PinBoxes extends StatelessWidget {
  final int length;
  final int filled;
  final bool hasError;

  const _PinBoxes({
    required this.length,
    required this.filled,
    required this.hasError,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < length; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 58,
            height: 64,
            decoration: BoxDecoration(
              color: context.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                width: 2,
                color: hasError
                    ? scheme.error
                    : i == filled
                    ? scheme.primary
                    : Colors.transparent,
              ),
            ),
            child: i < filled
                ? Center(
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: scheme.onSurface,
                        shape: BoxShape.circle,
                      ),
                    ),
                  )
                : null,
          ),
        ],
      ],
    );
  }
}
