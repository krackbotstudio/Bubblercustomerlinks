import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:video_player/video_player.dart';

import 'appearance.dart';
import 'auth.dart';
import 'brand_api.dart';
import 'customer_api.dart';

class LoginScreen extends StatefulWidget {
  final BrandInfo? brand;
  final bool enableVideo;
  final CustomerAuth auth;
  final DateTime Function()? now;
  final Future<void> Function(CustomerSession) onAuthenticated;
  final VoidCallback? onSkip;
  final VoidCallback? onChangeBrand;
  const LoginScreen({
    super.key,
    this.brand,
    this.enableVideo = true,
    required this.auth,
    this.now,
    required this.onAuthenticated,
    this.onSkip,
    this.onChangeBrand,
  });
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const _bareField = neuBareField;
  static const _muted = BrandColors.muted;

  static const _greetings = [
    (text: 'Welcome', lang: 'English'),
    (text: 'സ്വാഗതം', lang: 'മലയാളം'),
    (text: 'స్వాగతం', lang: 'తెలుగు'),
    (text: 'வணக்கம்', lang: 'தமிழ்'),
    (text: 'सुस्वागतम', lang: 'मराठी'),
    (text: 'स्वागत है', lang: 'हिन्दी'),
    (text: 'ಸುಸ್ವಾಗತ', lang: 'ಕನ್ನಡ'),
  ];

  int _greetingIndex = 0;
  Timer? _greetingTimer;
  bool _manualGreeting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startGreetingTimer();
  }

  void _startGreetingTimer() {
    _greetingTimer?.cancel();
    if (_manualGreeting) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _greetingTimer = Timer.periodic(const Duration(milliseconds: 2800), (_) {
      if (!mounted || requestId != null || _manualGreeting) return;
      setState(() {
        _greetingIndex = (_greetingIndex + 1) % _greetings.length;
      });
    });
  }

  void _selectGreeting(int index) {
    setState(() {
      _manualGreeting = true;
      _greetingIndex = index;
    });
    _greetingTimer?.cancel();
  }

  final phone = TextEditingController(), code = TextEditingController();
  final form = GlobalKey<FormState>();
  String? requestId, error, _sentChannel;
  String requestedPhone = '';
  bool busy = false;
  DateTime? resendAt;
  Timer? timer;
  DateTime get currentTime => widget.now?.call() ?? DateTime.now();
  int get remaining => resendAt == null
      ? 0
      : (resendAt!.difference(currentTime).inMilliseconds / 1000).ceil().clamp(
          0,
          60,
        );
  void cooldown() {
    timer?.cancel();
    resendAt = currentTime.add(const Duration(seconds: 60));
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (remaining == 0) timer?.cancel();
    });
  }

  Future<void> requestCode({bool resend = false, String? channel}) async {
    if (busy || (resend && remaining > 0)) return;
    if (!resend && !form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final number = resend ? requestedPhone : phone.text.trim();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = widget.auth is AuthApi
          ? await (widget.auth as AuthApi)
              .requestOtpWithChannel(number, channel: channel)
          : await widget.auth.requestOtp(number);
      if (!mounted) return;
      setState(() {
        requestId = result;
        _sentChannel = widget.auth is AuthApi
            ? (widget.auth as AuthApi).lastChannel
            : null;
        requestedPhone = number;
        code.clear();
        cooldown();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e is ApiException
            ? e.message
            : 'Could not send the code. Please try again.';
        if (e is ApiException && e.status == 429) cooldown();
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    if (busy || requestId == null || !form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final session = await widget.auth.verifyOtp(
        requestedPhone,
        code.text.trim(),
        requestId!,
      );
      if (!mounted) return;
      await widget.onAuthenticated(session);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => error = e is ApiException
            ? e.message
            : 'Could not verify the code. Please try again.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    _greetingTimer?.cancel();
    timer?.cancel();
    phone.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sending = requestId == null;
    final canSubmit = !busy && !(sending && remaining > 0);
    return Theme(
      data: customerTheme(false),
      child: DecoratedBox(
        decoration: pageBackdrop(false),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 60).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: AutofillGroup(
                    child: Form(
                      key: form,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: EdgeInsets.all(sending ? 18 : 14),
                                  decoration: neuRaised(
                                    false,
                                    radius: 36,
                                    depth: 9,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(20),
                                    child: BrandMark(
                                      url:
                                          widget.brand?.displayLogo ??
                                          AppConfig.brandLogoUrl,
                                      name:
                                          widget.brand?.name ??
                                          AppConfig.brandName,
                                      size: sending ? 112 : 84,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  widget.brand?.name ?? AppConfig.brandName,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: Bubbler.display,
                                    color: BrandColors.ink,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.6,
                                  ),
                                ),
                                if (widget.onChangeBrand != null) ...[
                                  const SizedBox(height: 6),
                                  InkWell(
                                    onTap: widget.onChangeBrand,
                                    borderRadius: BorderRadius.circular(12),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: const [
                                          Icon(Icons.swap_horiz_rounded,
                                              size: 16,
                                              color: Bubbler.ink),
                                          SizedBox(width: 4),
                                          Text(
                                            'Change laundry',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Bubbler.ink,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (sending) ...[
                            SizedBox(
                              height: 44,
                              child: Center(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 300),
                                  layoutBuilder: (currentChild, previousChildren) =>
                                      Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      ...previousChildren,
                                      if (currentChild != null) currentChild,
                                    ],
                                  ),
                                  transitionBuilder: (child, animation) =>
                                      FadeTransition(
                                    opacity: CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeInOut,
                                    ),
                                    child: child,
                                  ),
                                  child: Text(
                                    _greetings[_greetingIndex].text,
                                    key: ValueKey<int>(_greetingIndex),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: BrandColors.ink,
                                      fontFamily: Bubbler.display,
                                      fontSize: 32,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.8,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Sign in or sign up with your mobile number',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _muted,
                                fontSize: 14,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 10),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (int i = 0; i < _greetings.length; i++) ...[
                                    InkWell(
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () => _selectGreeting(i),
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 250),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 13,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _greetingIndex == i
                                              ? BrandColors.purple
                                              : Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                            color: _greetingIndex == i
                                                ? BrandColors.purple
                                                : Bubbler.line,
                                          ),
                                        ),
                                        child: Text(
                                          _greetings[i].lang,
                                          style: TextStyle(
                                            color: _greetingIndex == i
                                                ? BrandColors.primaryTextOnPrimary
                                                : Bubbler.ink,
                                            fontSize: 12,
                                            fontWeight: _greetingIndex == i
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (i < _greetings.length - 1)
                                      const SizedBox(width: 6),
                                  ],
                                ],
                              ),
                            ),
                          ] else ...[
                            const Text(
                              'Verification Code',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: BrandColors.ink,
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.4,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (_sentChannel == 'whatsapp')
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const FaIcon(
                                    FontAwesomeIcons.whatsapp,
                                    color: Color(0xFF25D366),
                                    size: 16,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Enter the 6-digit code sent via WhatsApp to +91 $requestedPhone',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: _muted,
                                        fontSize: 14,
                                        height: 1.4,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            else if (_sentChannel == 'sms')
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.sms_outlined,
                                    color: BrandColors.purple,
                                    size: 16,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Enter the 6-digit code sent via SMS to +91 $requestedPhone',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: _muted,
                                        fontSize: 14,
                                        height: 1.4,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            else
                              Text(
                                'Enter the 6-digit code sent to +91 $requestedPhone',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 14,
                                  height: 1.4,
                                ),
                              ),
                          ],
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
                            decoration: neuRaised(false, radius: 30, depth: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (sending) ...[
                                  raisedField(
                                    Row(
                                      children: [
                                        iconChip(
                                          const FaIcon(
                                            FontAwesomeIcons.whatsapp,
                                            color: Color(0xFF25D366),
                                            size: 18,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        const Text(
                                          '+91',
                                          style: TextStyle(
                                            color: BrandColors.ink,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Container(
                                          width: 1,
                                          height: 22,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          color: Bubbler.line,
                                        ),
                                        Expanded(
                                          child: TextFormField(
                                            key: const Key('phone'),
                                            controller: phone,
                                            enabled: !busy,
                                            keyboardType: TextInputType.phone,
                                            autofillHints: const [
                                              AutofillHints
                                                  .telephoneNumberNational,
                                            ],
                                            style: const TextStyle(
                                              color: BrandColors.ink,
                                              fontSize: 15,
                                            ),
                                            inputFormatters: [
                                              FilteringTextInputFormatter
                                                  .digitsOnly,
                                              LengthLimitingTextInputFormatter(
                                                10,
                                              ),
                                            ],
                                            decoration: _bareField.copyWith(
                                              hintText: 'Mobile number',
                                            ),
                                            validator: (value) =>
                                                RegExp(
                                                  r'^[6-9]\d{9}$',
                                                ).hasMatch(value ?? '')
                                                ? null
                                                : 'Enter a valid mobile number.',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      legalLink(
                                        context,
                                        'Terms & Conditions',
                                        widget.brand?.terms ?? '',
                                      ),
                                      const Text(
                                        '·',
                                        style: TextStyle(color: _muted),
                                      ),
                                      legalLink(
                                        context,
                                        'Privacy Policy',
                                        widget.brand?.privacy ?? '',
                                      ),
                                    ],
                                  ),
                                ] else
                                  raisedField(
                                    Row(
                                      children: [
                                        iconChip(
                                          const Icon(
                                            Icons.lock_outline_rounded,
                                            color: _muted,
                                            size: 19,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: TextFormField(
                                            key: const Key('otp-code'),
                                            controller: code,
                                            enabled: !busy,
                                            keyboardType: TextInputType.number,
                                            autofillHints: const [
                                              AutofillHints.oneTimeCode,
                                            ],
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color: BrandColors.ink,
                                              fontSize: 24,
                                              letterSpacing: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                            inputFormatters: [
                                              FilteringTextInputFormatter
                                                  .digitsOnly,
                                              LengthLimitingTextInputFormatter(
                                                6,
                                              ),
                                            ],
                                            decoration: _bareField.copyWith(
                                              hintText: '••••••',
                                            ),
                                            validator: (value) =>
                                                RegExp(
                                                  r'^\d{6}$',
                                                ).hasMatch(value ?? '')
                                                ? null
                                                : 'Enter the 6-digit code.',
                                            onFieldSubmitted: (_) => confirm(),
                                          ),
                                        ),
                                        const SizedBox(width: 50),
                                      ],
                                    ),
                                  ),
                                if (error != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 14),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        error!,
                                        style: const TextStyle(
                                          color: Color(0xFFD64550),
                                          fontSize: 13,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 22),
                                // Gradient, glow and disabled fade come from
                                // the shared FilledButton theme.
                                FilledButton(
                                  key: Key(sending ? 'send-otp' : 'verify-otp'),
                                  onPressed: canSubmit
                                      ? (sending
                                            ? () => requestCode()
                                            : confirm)
                                      : null,
                                  child: Text(
                                    busy
                                        ? (sending ? 'Sending…' : 'Verifying…')
                                        : sending
                                        ? (remaining > 0
                                              ? 'Try again in ${remaining}s'
                                              : 'Accept & Send OTP')
                                        : 'Confirm',
                                  ),
                                ),
                                if (!sending) ...[
                                  const SizedBox(height: 16),
                                  OutlinedButton(
                                    key: const Key('resend-otp'),
                                    onPressed: busy || remaining > 0
                                        ? null
                                        : () => requestCode(resend: true),
                                    child: Text(
                                      remaining > 0
                                          ? 'Resend in ${remaining}s'
                                          : (_sentChannel == 'whatsapp'
                                              ? 'Resend via WhatsApp'
                                              : 'Resend code'),
                                    ),
                                  ),
                                  if (_sentChannel == 'whatsapp') ...[
                                    const SizedBox(height: 8),
                                    TextButton.icon(
                                      key: const Key('resend-sms-otp'),
                                      onPressed: busy || remaining > 0
                                          ? null
                                          : () => requestCode(
                                              resend: true, channel: 'sms'),
                                      icon: const Icon(Icons.sms_outlined, size: 16),
                                      label: const Text('Send via SMS instead (Twilio)'),
                                    ),
                                  ],
                                  const SizedBox(height: 6),
                                  TextButton(
                                    key: const Key('change-phone'),
                                    onPressed: busy
                                        ? null
                                        : () => setState(() {
                                            requestId = null;
                                            code.clear();
                                            error = null;
                                          }),
                                    child: const Text('Change number'),
                                  ),
                                ],
                                if (sending && widget.onSkip != null) ...[
                                  const SizedBox(height: 24),
                                  const Row(
                                    children: [
                                      Expanded(
                                        child: Divider(
                                          color: Bubbler.line,
                                        ),
                                      ),
                                      Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Text(
                                          'OR',
                                          style: TextStyle(
                                            color: _muted,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 1.4,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Divider(
                                          color: Bubbler.line,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 18),
                                  Center(
                                    child: DecoratedBox(
                                      decoration: neuRaised(
                                        false,
                                        radius: 26,
                                        depth: 5,
                                      ),
                                      child: TextButton.icon(
                                        key: const Key('login-skip'),
                                        style: TextButton.styleFrom(
                                          foregroundColor: BrandColors.ink,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 22,
                                            vertical: 14,
                                          ),
                                          shape: const StadiumBorder(),
                                          textStyle: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        onPressed: busy ? null : widget.onSkip,
                                        icon: Icon(
                                          Icons.person_outline_rounded,
                                          size: 18,
                                          color: Bubbler.ink,
                                        ),
                                        label: const Text('Continue as guest'),
                                      ),
                                    ),
                                  ),
                                ],
                                if (sending) ...[
                                  const SizedBox(height: 22),
                                  Text.rich(
                                    TextSpan(
                                      style: const TextStyle(
                                        color: _muted,
                                        fontSize: 13,
                                      ),
                                      children: [
                                        TextSpan(text: 'New to ${widget.brand?.name ?? AppConfig.brandName}? '),
                                        TextSpan(
                                          text: 'Verify your number to sign up',
                                          style: TextStyle(
                                            color: Bubbler.ink,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 24),
                          const StudioCredit(),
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
    );
  }

  Widget raisedField(Widget child) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: neuRaised(false, radius: 20, depth: 5),
    child: child,
  );

  Widget iconChip(Widget icon) => IconChip(icon);

  Widget legalLink(BuildContext context, String label, String body) =>
      TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Bubbler.ink,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        onPressed: () => showDocument(context, label, body),
        child: Text(label),
      );
}

class StudioCredit extends StatelessWidget {
  final bool forceWhite;
  const StudioCredit({super.key, this.forceWhite = false});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Flexible(
        child: Text(
          'Designed & Developed by',
          style: TextStyle(
            fontSize: 11,
            color: forceWhite
                ? Colors.white
                : Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: .58),
          ),
        ),
      ),
      const SizedBox(width: 6),
      // Full-colour Tectangle mark; the light variant swaps the charcoal
      // lettering for white on dark backgrounds and keeps the yellow.
      Image.asset(
        forceWhite || Theme.of(context).brightness == Brightness.dark
            ? 'assets/tectangle-logo-light.png'
            : 'assets/tectangle-logo.png',
        height: 22,
        fit: BoxFit.contain,
        semanticLabel: 'Tectangle',
      ),
    ],
  );
}

class LoginVideo extends StatefulWidget {
  const LoginVideo({super.key});
  @override
  State<LoginVideo> createState() => _LoginVideoState();
}

class _LoginVideoState extends State<LoginVideo> with WidgetsBindingObserver {
  late final VideoPlayerController controller;
  bool ready = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = VideoPlayerController.asset(
      'assets/service-icons/download.mp4',
    );
    initialize();
  }

  Future<void> initialize() async {
    try {
      await controller.initialize();
      if (!mounted) return;
      await controller.setLooping(true);
      await controller.setVolume(0);
      if (!mounted) return;
      setState(() => ready = true);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await controller.play();
      }
    } catch (_) {
      /* Retain the black background if playback is unavailable. */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!ready) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(controller.play());
    } else {
      unawaited(controller.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !ready
      ? const SizedBox.expand()
      : IgnorePointer(
          child: ClipRect(
            child: SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: controller.value.size.width,
                  height: controller.value.size.height,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
          ),
        );
}
