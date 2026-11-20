import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

/// A row of boxes that fill in as digits are typed: an SMS code (with
/// one-time-code autofill), or a PIN shown as dots when [obscure].
class CodeInput extends StatelessWidget {
  final TextEditingController controller;
  final int length;
  final bool hasError;
  final bool autofocus;
  final bool obscure;
  final ValueChanged<String> onChanged;

  const CodeInput({
    super.key,
    required this.controller,
    required this.length,
    required this.onChanged,
    this.hasError = false,
    this.autofocus = false,
    this.obscure = false,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => _CodeBoxes(
            length: length,
            code: value.text,
            hasError: hasError,
            obscure: obscure,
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
              autofillHints: obscure ? null : const [AutofillHints.oneTimeCode],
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

class _CodeBoxes extends StatelessWidget {
  final int length;
  final String code;
  final bool hasError;
  final bool obscure;

  const _CodeBoxes({
    required this.length,
    required this.code,
    required this.hasError,
    required this.obscure,
  });

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - _gap * (length - 1)) / length
            : 54.0;
        final width = available.clamp(36.0, 54.0);

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < length; i++) ...[
              if (i > 0) const SizedBox(width: _gap),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: width,
                height: width * 1.15,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    width: 2,
                    color: hasError
                        ? scheme.error
                        : i == code.length
                        ? scheme.primary
                        : Colors.transparent,
                  ),
                ),
                child: i >= code.length
                    ? null
                    : obscure
                    ? Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: scheme.onSurface,
                          shape: BoxShape.circle,
                        ),
                      )
                    : Text(
                        code[i],
                        style: TextStyle(
                          fontSize: width * 0.45,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
              ),
            ],
          ],
        );
      },
    );
  }
}
