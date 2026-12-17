import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/avatar.dart';
import '../providers/auth_provider.dart';
import '../widgets/code_input.dart';
import 'selfie_verification_screen.dart';

const _codeLength = 6;

enum _Step { details, code }

/// Log in with a mobile number and the code texted to it. Sign-up also
/// takes a selfie and a name, then verifies the number the same way.
///
/// The code comes from Firebase or from ChatWBee's own SMS gateway,
/// whichever the server asks for (admins switch when Firebase is down).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _mobileNumber = TextEditingController();
  final _code = TextEditingController();

  CountryCode _country = CountryCode.sriLanka;
  bool _isSigningUp = false;
  _Step _step = _Step.details;
  bool _sendingCode = false;
  bool _verifying = false;
  bool _verifyingSelfie = false;
  String? _error;
  Uint8List? _photoBytes;

  /// Sign-up's face verification, to scroll to when it's missing.
  final _faceKey = GlobalKey();
  static const _noFace = 'Please verify your face to continue.';

  /// The code texted to the number, for checking what the user types.
  SentCode? _sent;

  /// Bumped when the user abandons a code request, so its late callbacks
  /// are ignored.
  int _request = 0;

  /// When another code can be sent to the number in [_sent].
  DateTime? _resendAt;

  /// Numbers the server won't text yet, until when, and why
  /// (MOBILE_INTEGRATION §3). A limit can be the number's own, so another
  /// number can still be tried.
  final _limits = <String, ({DateTime until, String message})>{};

  /// Runs while there is something to count down to.
  Timer? _countdown;

  bool get _busy => _sendingCode || _verifying;

  @override
  void initState() {
    super.initState();
    // Another number may not have to wait.
    _mobileNumber.addListener(() {
      if (_limits.isNotEmpty) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _name.dispose();
    _mobileNumber.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _sendCode({bool resend = false}) async {
    if (_busy) return;

    final String phoneNumber;
    if (resend) {
      phoneNumber = _sent!.phoneNumber;
    } else {
      FocusScope.of(context).unfocus();
      // Everything missing says so at once.
      final valid = _formKey.currentState!.validate();
      if (_isSigningUp && _photoBytes == null) {
        setState(() => _error = _noFace);
        _showFace();
        return;
      }
      if (!valid) return;
      phoneNumber = _fullMobileNumber;
      // From the keyboard, as the button is off.
      if (_waitFor(_limits[phoneNumber]?.until) != null) return;
    }

    final request = ++_request;
    bool isCurrent() => mounted && request == _request;

    setState(() {
      _sendingCode = true;
      _error = null;
    });
    try {
      await ref
          .read(authProvider.notifier)
          .sendCode(
            phoneNumber,
            resend: resend ? _sent : null,
            onCodeSent: (sent) {
              if (!isCurrent()) return;
              _code.clear();
              setState(() {
                _sent = sent;
                _sendingCode = false;
                _step = _Step.code;
                _resendAt = clock.now().add(sent.resendAfter);
              });
              _countDown();
            },
            // Android can read a Firebase SMS (or verify the number) by
            // itself.
            onVerified: (credential) {
              if (!isCurrent()) return;
              _signIn(credential);
            },
            onFailed: (error) {
              if (!isCurrent()) return;
              final retryAt = error.retryAt;
              setState(() {
                _sendingCode = false;
                _error = error.message;
                if (retryAt == null || _waitFor(retryAt) == null) return;
                _limits[phoneNumber] = (until: retryAt, message: error.message);
                if (resend) {
                  _resendAt = retryAt;
                } else {
                  // Shown with the number it's about.
                  _error = null;
                }
              });
              _countDown();
            },
          );
    } catch (e) {
      if (!isCurrent()) return;
      setState(() {
        _sendingCode = false;
        _error = e.toString();
      });
    }
  }

  void _onCodeChanged(String code) {
    if (_error != null) setState(() => _error = null);
    final sent = _sent;
    if (code.length == _codeLength && sent != null) {
      _signIn(ref.read(authProvider.notifier).credentialFromCode(sent, code));
    }
  }

  Future<void> _signIn(PhoneCredential credential) async {
    if (_verifying) return;
    final request = _request;

    setState(() {
      _verifying = true;
      _sendingCode = false;
      _error = null;
    });
    try {
      // On success AuthGate replaces this screen.
      await ref
          .read(authProvider.notifier)
          .signIn(
            credential,
            signUp: _isSigningUp
                ? SignUpDetails(name: _name.text, photoBytes: _photoBytes)
                : null,
          );
    } on AuthException catch (e) {
      if (!mounted || request != _request) return;
      _code.clear();
      if (e.code == 'account_not_found') {
        unawaited(_offerSignUp());
      } else {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (!mounted || request != _request) return;
      _code.clear();
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  /// Logging in with a number that has no account: back to the number,
  /// with the choice to sign up with it or fix it.
  Future<void> _offerSignUp() async {
    final number = _sent?.phoneNumber ?? _fullMobileNumber;
    _changeNumber();
    final signUp = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('No account found'),
        content: Text(
          "There's no ChatWBee account for $number. "
          'Sign up to create one, or check the number.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Change number'),
          ),
          FilledButton(
            key: const ValueKey('offer-sign-up'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign up'),
          ),
        ],
      ),
    );
    if (signUp == true && mounted) {
      setState(() {
        _isSigningUp = true;
        _error = null;
      });
    }
  }

  /// Updates what's left to wait every second, by the time of day: it's
  /// still right after the app was in the background.
  void _countDown() {
    _countdown?.cancel();
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      setState(() {
        _limits.removeWhere((_, limit) {
          final over = _waitFor(limit.until) == null;
          if (over && _error == limit.message) _error = null;
          return over;
        });
      });
      if (_limits.isEmpty && _waitFor(_resendAt) == null) timer.cancel();
    });
  }

  /// What's left until [time] in whole seconds, e.g. "0:45", or `null` once
  /// it has come.
  String? _waitFor(DateTime? time) {
    if (time == null) return null;
    final left = time.difference(clock.now());
    if (left <= Duration.zero) return null;
    final seconds = (left.inMilliseconds / Duration.millisecondsPerSecond)
        .ceil();
    return formatDuration(Duration(seconds: seconds));
  }

  void _changeNumber() {
    _request++;
    _code.clear();
    setState(() {
      _step = _Step.details;
      _sent = null;
      _resendAt = null;
      _sendingCode = false;
      _error = null;
    });
  }

  void _toggleMode() {
    setState(() {
      _isSigningUp = !_isSigningUp;
      _error = null;
    });
  }

  String get _fullMobileNumber {
    final digits = _mobileNumber.text.replaceAll(RegExp(r'\D'), '');
    final nationalNumber = digits.replaceFirst(RegExp(r'^0+'), '');
    return '${_country.dialCode}$nationalNumber';
  }

  String? _validateMobileNumber(String? value) {
    final digits = value?.replaceAll(RegExp(r'\D'), '') ?? '';
    if (digits.isEmpty) return 'Please enter your mobile number';
    if (digits.length < 6 || digits.length > 15) {
      return 'Enter a valid mobile number';
    }
    return null;
  }

  Future<void> _chooseCountry() async {
    final country = await showModalBottomSheet<CountryCode>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _CountryPickerSheet(),
    );
    if (country != null && mounted) {
      setState(() => _country = country);
    }
  }

  /// Scrolls up to the face verification if it's above the screen.
  void _showFace() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final face = _faceKey.currentContext;
    if (face == null || !face.mounted) return;
    Scrollable.ensureVisible(
      face,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  });

  Future<void> _pickPhoto() async {
    setState(() {
      _verifyingSelfie = true;
      _error = null;
    });
    try {
      final photoBytes = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(builder: (_) => const SelfieVerificationScreen()),
      );
      if (photoBytes != null && mounted) {
        setState(() {
          _photoBytes = photoBytes;
          _error = null;
        });
      }
    } finally {
      if (mounted) setState(() => _verifyingSelfie = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back from the code step returns to the number, not out of the app.
      canPop: _step == _Step.details,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_verifying) _changeNumber();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: _step == _Step.code ? _codeStep() : _detailsStep(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailsStep() {
    final textTheme = Theme.of(context).textTheme;
    final limit = _limits[_fullMobileNumber];
    final wait = _waitFor(limit?.until);
    final error = wait != null ? limit!.message : _error;

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_isSigningUp) ...[
            const Center(child: _Logo()),
            const SizedBox(height: 28),
          ],
          Text(
            _isSigningUp ? 'Join ChatWBee' : 'Welcome back 👋',
            textAlign: TextAlign.center,
            style: textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            _isSigningUp
                ? 'Verify your face and your number to create your account.'
                : "Enter your mobile number and we'll text you a code to log in.",
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext, fontSize: 15),
          ),
          const SizedBox(height: 36),
          if (_isSigningUp) ...[
            _FaceVerification(
              key: _faceKey,
              photo: _photoBytes,
              opening: _verifyingSelfie,
              missing: _error == _noFace,
              onStart: _verifyingSelfie || _busy ? null : _pickPhoto,
            ),
            const SizedBox(height: 22),
            const _FieldLabel('Full name'),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              inputFormatters: [LengthLimitingTextInputFormatter(50)],
              decoration: const InputDecoration(
                hintText: 'Your full name',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Please enter your name'
                  : null,
            ),
            const SizedBox(height: 18),
          ],
          const _FieldLabel('Mobile number'),
          _MobileNumberField(
            controller: _mobileNumber,
            country: _country,
            onChooseCountry: _chooseCountry,
            onSubmitted: () => _sendCode(),
            validator: _validateMobileNumber,
          ),
          const SizedBox(height: 18),
          if (error != null) ...[
            _ErrorBanner(message: error),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          _PrimaryButton(
            label: wait == null ? 'Send code' : 'Send code in $wait',
            loading: _busy,
            onPressed: wait == null ? () => _sendCode() : null,
          ),
          const SizedBox(height: 28),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              Text(
                _isSigningUp
                    ? 'Already have an account? '
                    : "Don't have an account? ",
                style: TextStyle(color: context.subtext),
              ),
              GestureDetector(
                onTap: _busy ? null : _toggleMode,
                child: Text(
                  _isSigningUp ? 'Login' : 'Sign up',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _codeStep() {
    final scheme = Theme.of(context).colorScheme;
    final resendIn = _waitFor(_resendAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            tooltip: 'Change number',
            onPressed: _verifying ? null : _changeNumber,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.sms_outlined, size: 40, color: scheme.primary),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'Enter the code',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        Text(
          'We sent a $_codeLength-digit code to\n${_sent?.phoneNumber ?? ''}',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext, fontSize: 15),
        ),
        const SizedBox(height: 32),
        CodeInput(
          controller: _code,
          length: _codeLength,
          hasError: _error != null,
          autofocus: true,
          onChanged: _onCodeChanged,
        ),
        const SizedBox(height: 20),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 24),
          child: _verifying
              ? const Center(
                  child: SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                )
              : _error != null
              ? Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.error,
                    fontWeight: FontWeight.w500,
                  ),
                )
              : null,
        ),
        const SizedBox(height: 20),
        Center(
          child: resendIn != null
              ? Text(
                  'Resend code in $resendIn',
                  style: TextStyle(color: context.subtext),
                )
              : TextButton.icon(
                  onPressed: _busy ? null : () => _sendCode(resend: true),
                  icon: _sendingCode
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  label: const Text('Resend code'),
                ),
        ),
        TextButton(
          onPressed: _verifying ? null : _changeNumber,
          child: const Text('Change number'),
        ),
      ],
    );
  }
}

class CountryCode {
  final String name;
  final String flag;
  final String dialCode;

  const CountryCode({
    required this.name,
    required this.flag,
    required this.dialCode,
  });

  static const sriLanka = CountryCode(
    name: 'Sri Lanka',
    flag: '🇱🇰',
    dialCode: '+94',
  );

  static const values = [
    sriLanka,
    CountryCode(name: 'India', flag: '🇮🇳', dialCode: '+91'),
    CountryCode(name: 'United States', flag: '🇺🇸', dialCode: '+1'),
    CountryCode(name: 'United Kingdom', flag: '🇬🇧', dialCode: '+44'),
    CountryCode(name: 'Australia', flag: '🇦🇺', dialCode: '+61'),
    CountryCode(name: 'Canada', flag: '🇨🇦', dialCode: '+1'),
    CountryCode(name: 'United Arab Emirates', flag: '🇦🇪', dialCode: '+971'),
    CountryCode(name: 'Qatar', flag: '🇶🇦', dialCode: '+974'),
    CountryCode(name: 'Saudi Arabia', flag: '🇸🇦', dialCode: '+966'),
    CountryCode(name: 'Singapore', flag: '🇸🇬', dialCode: '+65'),
    CountryCode(name: 'Malaysia', flag: '🇲🇾', dialCode: '+60'),
    CountryCode(name: 'Japan', flag: '🇯🇵', dialCode: '+81'),
    CountryCode(name: 'Germany', flag: '🇩🇪', dialCode: '+49'),
    CountryCode(name: 'France', flag: '🇫🇷', dialCode: '+33'),
    CountryCode(name: 'Italy', flag: '🇮🇹', dialCode: '+39'),
    CountryCode(name: 'New Zealand', flag: '🇳🇿', dialCode: '+64'),
    CountryCode(name: 'South Africa', flag: '🇿🇦', dialCode: '+27'),
    CountryCode(name: 'Pakistan', flag: '🇵🇰', dialCode: '+92'),
    CountryCode(name: 'Bangladesh', flag: '🇧🇩', dialCode: '+880'),
    CountryCode(name: 'Nepal', flag: '🇳🇵', dialCode: '+977'),
  ];
}

class _MobileNumberField extends StatelessWidget {
  final TextEditingController controller;
  final CountryCode country;
  final VoidCallback onChooseCountry;
  final VoidCallback onSubmitted;
  final FormFieldValidator<String> validator;

  const _MobileNumberField({
    required this.controller,
    required this.country,
    required this.onChooseCountry,
    required this.onSubmitted,
    required this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.phone,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.telephoneNumber],
      validator: validator,
      onFieldSubmitted: (_) => onSubmitted(),
      decoration: InputDecoration(
        hintText: 'Mobile number',
        prefixIconConstraints: const BoxConstraints(
          minWidth: 112,
          minHeight: 56,
        ),
        prefixIcon: InkWell(
          onTap: onChooseCountry,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(country.flag, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 5),
                Text(
                  country.dialCode,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Icon(Icons.arrow_drop_down_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CountryPickerSheet extends StatefulWidget {
  const _CountryPickerSheet();

  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final countries = CountryCode.values
        .where(
          (country) =>
              country.name.toLowerCase().contains(query) ||
              country.dialCode.contains(query),
        )
        .toList();

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Text(
                'Choose country code',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  hintText: 'Search country or code',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: countries.length,
                itemBuilder: (context, index) {
                  final country = countries[index];
                  return ListTile(
                    leading: Text(
                      country.flag,
                      style: const TextStyle(fontSize: 24),
                    ),
                    title: Text(country.name),
                    trailing: Text(
                      country.dialCode,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    onTap: () => Navigator.of(context).pop(country),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return const AppLogo(markSize: 92, showName: true);
  }
}

/// Sign-up's first step: a selfie proving a live face, which becomes the
/// profile photo. It says plainly that it's needed and how it goes; once
/// taken, the photo opens large when tapped.
class _FaceVerification extends StatelessWidget {
  const _FaceVerification({
    super.key,
    required this.photo,
    required this.opening,
    required this.missing,
    required this.onStart,
  });

  final Uint8List? photo;

  /// The verification screen is on its way.
  final bool opening;

  /// Sign-up was tried without it.
  final bool missing;

  /// `null` while it can't start.
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final photo = this.photo;
    final done = photo != null;
    final wanted = missing && !done;
    final accent = wanted ? scheme.error : scheme.primary;
    final starting = opening
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : null;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: wanted ? 0.9 : 0.3),
          width: wanted ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (done)
                _SelfiePhoto(photo)
              else
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.face_retouching_natural,
                    size: 32,
                    color: accent,
                  ),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          done ? 'Face verified' : 'Face verification',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (done)
                          Icon(
                            Icons.verified_rounded,
                            size: 20,
                            color: scheme.primary,
                          )
                        else
                          _Tag('Required', color: accent),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      done
                          ? "It'll be your profile photo. Tap it to see it "
                                'larger.'
                          : "A quick selfie, so we know it's really you. "
                                "It'll be your profile photo.",
                      style: TextStyle(
                        color: context.subtext,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!done) ...[
            const SizedBox(height: 16),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _HowStep(Icons.crop_free_rounded, '1. Fit your face'),
                ),
                Expanded(child: _HowStep(Icons.visibility_rounded, '2. Blink')),
                Expanded(
                  child: _HowStep(Icons.turn_left_rounded, '3. Turn left'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (done)
            OutlinedButton.icon(
              onPressed: onStart,
              icon: starting ?? const Icon(Icons.refresh_rounded),
              label: Text(opening ? 'Opening camera…' : 'Verify again'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
              ),
            )
          else
            FilledButton.icon(
              onPressed: onStart,
              icon: starting ?? const Icon(Icons.camera_alt_rounded),
              label: Text(
                opening ? 'Opening camera…' : 'Start face verification',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                // The dark theme's red is pale; its green isn't.
                foregroundColor: wanted ? scheme.onError : Colors.white,
                minimumSize: const Size.fromHeight(48),
              ),
            ),
        ],
      ),
    );
  }
}

/// The selfie, small; tapping it shows it large, to zoom into.
class _SelfiePhoto extends StatelessWidget {
  const _SelfiePhoto(this.photo);

  final Uint8List photo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Your photo. Tap to see it larger.',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showAvatarPopup(
          context,
          User(id: 'signup-photo', name: 'Your photo', photoBytes: photo),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Avatar(
              user: User(id: 'signup-photo', name: '', photoBytes: photo),
              size: 64,
              showOnline: false,
            ),
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
                child: Icon(
                  Icons.zoom_in_rounded,
                  size: 14,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small coloured label, e.g. "Required".
class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

/// One of the things face verification asks for.
class _HowStep extends StatelessWidget {
  const _HowStep(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: scheme.surface,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: scheme.primary),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext, fontSize: 12),
        ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;

  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final bool loading;

  /// `null`: it can't be pressed yet, and looks faded.
  final VoidCallback? onPressed;

  const _PrimaryButton({
    required this.label,
    required this.loading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final button = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          colors: [
            Theme.of(context).colorScheme.primary,
            Color.lerp(
              Theme.of(context).colorScheme.primary,
              Colors.black,
              0.22,
            )!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
      ),
    );
    return onPressed == null ? Opacity(opacity: 0.7, child: button) : button;
  }
}
