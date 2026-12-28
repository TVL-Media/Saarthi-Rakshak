import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/api_client.dart';
import '../../config.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../legal/legal_screen.dart';
import 'phone_otp.dart';
import 'profile_screen.dart';

/// Login and Sign up with phone number + OTP (design frame 3 "Create Account").
/// Phase 1 uses the phone only: no email, password, Google or Apple.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.signUp = false});

  /// Open on the Sign up page instead of Login.
  final bool signUp;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

/// Builds made with DEV_LOGIN=true (debug or the closed-test APK): no Firebase SMS, the code is
/// checked by our server.
bool get _testLogin => AppConfig.devLogin;

class _LoginScreenState extends State<LoginScreen> {
  late bool _signUp = widget.signUp;
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _phoneFocus = FocusNode();
  bool _agreed = false;
  final _phone = TextEditingController();
  final _code = TextEditingController();
  PhoneOtp? _otp;
  String? _e164;
  String? _error;
  int _resends = 0;
  int _wait = 0;
  Timer? _timer;
  late final _terms = TapGestureRecognizer()..onTap = () => LegalScreen.open(context, LegalPage.terms);
  late final _privacy = TapGestureRecognizer()..onTap = () => LegalScreen.open(context, LegalPage.privacy);

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _phone.addListener(_changed);
  }

  /// Redraws the keyboard's action key (Next, then Done once everything is filled).
  void _changed() => setState(() {});

  @override
  void dispose() {
    _timer?.cancel();
    _terms.dispose();
    _privacy.dispose();
    _name.removeListener(_changed);
    _phone.removeListener(_changed);
    _nameFocus.dispose();
    _phoneFocus.dispose();
    _name.dispose();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startWait(int seconds) {
    _timer?.cancel();
    setState(() => _wait = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  Future<void> _send() async {
    if (_signUp) {
      final problem = checkProfileName(_name.text);
      if (problem != null) {
        setState(() => _error = problem);
        return;
      }
      if (!_agreed) {
        setState(() => _error = 'Please agree to the Terms & Conditions.');
        return;
      }
    }
    final e164 = normaliseIndianMobile(_phone.text);
    if (e164 == null) {
      setState(() => _error = 'Enter a 10-digit Indian mobile number.');
      return;
    }
    if (_testLogin) {
      setState(() {
        _error = null;
        _e164 = e164;
      });
      return;
    }
    if (!firebaseReady) {
      setState(() => _error = 'Login is not set up in this build of the app (Firebase settings missing).');
      return;
    }
    setState(() => _error = null);
    _otp ??= PhoneOtp();
    try {
      final instant = await _otp!.send(e164);
      if (instant != null) return await _finish(instant);
      setState(() => _e164 = e164);
      // Resend after 30 s; after 3 resends wait 15 minutes (plan 7.4).
      _startWait(_resends >= 3 ? 15 * 60 : 30);
    } on OtpError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _verify() async {
    if (_code.text.trim().length != 6) {
      setState(() => _error = 'Enter the 6-digit OTP.');
      return;
    }
    if (_testLogin) {
      try {
        await AppScope.read(context).loginWithDevCode(_e164!, _code.text.trim(), signUpName: _signUpName);
      } on ApiException catch (e) {
        if (mounted) setState(() => _error = e.message);
      }
      return;
    }
    try {
      await _finish(await _otp!.verify(_code.text.trim()));
    } on OtpError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _finish(String idToken) async {
    try {
      await AppScope.read(context).loginWithFirebaseToken(idToken, signUpName: _signUpName);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  String? get _signUpName => _signUp ? _name.text.trim() : null;

  void _switchMode() => setState(() {
    _signUp = !_signUp;
    _error = null;
  });

  void _goBack() {
    if (_e164 != null) {
      _backToNumber();
    } else if (_signUp) {
      _switchMode();
    } else {
      AppScope.read(context).backToWelcome();
    }
  }

  void _backToNumber() => setState(() {
    _e164 = null;
    _code.clear();
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final codeStep = _e164 != null;
    return Scaffold(
      backgroundColor: Colors.white,
      body: codeStep ? _codePage(context) : _numberPage(context),
    );
  }

  /// Design 006: "Enter the code we sent", the boxes, "New code in 0:24" and Verify.
  Widget _codePage(BuildContext context) {
    final mm = '${_wait ~/ 60}:${(_wait % 60).toString().padLeft(2, '0')}';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconButton(key: const Key('back'), onPressed: _goBack, icon: const Icon(Icons.arrow_back, size: 24, color: AppColors.ink)),
            const SizedBox(width: 4),
            const Text('Enter the code we sent', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          ]),
          const Divider(height: 24, color: AppColors.line),
          Text(
            _testLogin ? 'Enter the test code for ${_pretty(_e164!)}' : 'By SMS to ${_pretty(_e164!)}',
            style: const TextStyle(fontSize: 16, color: AppColors.muted),
          ),
          if (_testLogin) ...[
            const SizedBox(height: 12),
            const NoticeBox(text: 'Test mode (development only): any mobile number works with the test code from the server'),
          ],
          const SizedBox(height: 20),
          _OtpBoxes(key: const Key('otp'), controller: _code, onDone: _verify),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: GestureDetector(
                onTap: _wait > 0
                    ? null
                    : () {
                        _resends++;
                        _send();
                      },
                child: Text(
                  _wait > 0 ? 'New code in $mm' : 'Send a new code',
                  style: TextStyle(fontSize: 15.5, color: _wait > 0 ? AppColors.muted : AppColors.red, fontWeight: _wait > 0 ? FontWeight.w400 : FontWeight.w700),
                ),
              ),
            ),
            GestureDetector(
              onTap: _backToNumber,
              child: const Text('Change number', style: TextStyle(fontSize: 15.5, color: AppColors.red, fontWeight: FontWeight.w700)),
            ),
          ]),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 15, fontWeight: FontWeight.w700)),
          ],
          const Spacer(),
          BusyButton(label: 'Verify', onPressed: _verify),
          const SizedBox(height: 20),
        ]),
      ),
    );
  }

  /// Designs 005 and 007: the dusk street with the logo, then "Log in or sign up".
  Widget _numberPage(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // With the keyboard open the photo shrinks so the phone field and Send code stay visible.
    // The Scaffold hides the keyboard from MediaQuery below it, so ask the window itself.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0 || View.of(context).viewInsets.bottom > 0;
    final nameOk = !_signUp || checkProfileName(_name.text) == null;
    final phoneOk = normaliseIndianMobile(_phone.text) != null;
    final allFilled = nameOk && phoneOk;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: (keyboard ? 110 : 230) + top,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
          child: Stack(fit: StackFit.expand, children: [
            Image.asset('assets/photos/market.jpg', fit: BoxFit.cover, alignment: const Alignment(0, -0.5)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.5, 1], colors: [Color(0x00000000), Color(0xB3000000)]),
              ),
            ),
            Positioned(
              top: top + 8,
              left: 12,
              child: IconButton(
                key: const Key('back'),
                onPressed: _goBack,
                icon: Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Icon(Icons.arrow_back, size: 22, color: AppColors.ink),
                ),
              ),
            ),
            Positioned(
              left: keyboard ? 70 : 20,
              bottom: keyboard ? 58 : 16,
              child: Row(children: [
                ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.asset('assets/images/logo.png', width: keyboard ? 40 : 52, height: keyboard ? 40 : 52, fit: BoxFit.cover)),
                const SizedBox(width: 14),
                const Text('Sarthi Rakshak', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
              ]),
            ),
          ]),
        ),
      ),
      Expanded(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 22, 20, MediaQuery.paddingOf(context).bottom + 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(_signUp ? 'Create account' : 'Log in or sign up',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                  const SizedBox(height: 16),
                  if (_testLogin) ...[
                    const NoticeBox(text: 'Test mode (development only): any mobile number works with the test code from the server'),
                    const SizedBox(height: 14),
                  ],
                  if (_signUp) ...[
                    const _FieldLabel('Full name'),
                    TextField(
                      key: const Key('name'),
                      controller: _name,
                      focusNode: _nameFocus,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _phoneFocus.requestFocus(),
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const [AutofillHints.name],
                      decoration: const InputDecoration(hintText: 'Enter your full name'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  // One field: +91, a thin line, then the number.
                  Container(
                    height: 58,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line, width: 1.3)),
                    child: Row(children: [
                      const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('+91', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                      Container(width: 1, height: 26, color: AppColors.line),
                      Expanded(
                        child: TextField(
                          key: const Key('phone'),
                          controller: _phone,
                          focusNode: _phoneFocus,
                          // Next until the name and the number are both filled, then Done.
                          textInputAction: allFilled ? TextInputAction.done : TextInputAction.next,
                          keyboardType: TextInputType.phone,
                          autofillHints: const [AutofillHints.telephoneNumber],
                          inputFormatters: [IndianMobileFormatter()],
                          style: const TextStyle(fontSize: 16),
                          decoration: const InputDecoration(
                            hintText: '98765 43210',
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(horizontal: 14),
                          ),
                          onSubmitted: (_) => allFilled ? _send() : (nameOk ? _send() : _nameFocus.requestFocus()),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  const Text('We’ll text you a code. There’s no password.', style: TextStyle(fontSize: 14.5, color: AppColors.muted)),
                  if (_signUp) ...[
                    const SizedBox(height: 16),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Checkbox(
                        key: const Key('terms'),
                        value: _agreed,
                        activeColor: AppColors.red,
                        side: const BorderSide(color: Color(0xFF8793A5), width: 1.5),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        visualDensity: VisualDensity.compact,
                        onChanged: (v) => setState(() => _agreed = v ?? false),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text.rich(
                            TextSpan(style: const TextStyle(fontSize: 15, height: 1.35, color: AppColors.ink), children: [
                              const TextSpan(text: 'I agree to the '),
                              TextSpan(text: 'Terms and Conditions', style: const TextStyle(fontWeight: FontWeight.w700), recognizer: _terms),
                              const TextSpan(text: ' and '),
                              TextSpan(text: 'Privacy Policy', style: const TextStyle(fontWeight: FontWeight.w700), recognizer: _privacy),
                              const TextSpan(text: '.'),
                            ]),
                          ),
                        ),
                      ),
                    ]),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 15, fontWeight: FontWeight.w700)),
                  ],
                ]),
              ),
            ),
            BusyButton(label: 'Send code', onPressed: _send),
            SizedBox(
              height: 56,
              child: Center(
                child: GestureDetector(
                  key: const Key('switch-mode'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _switchMode,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _signUp ? 'Already have an account? Log in' : 'New here? Create account',
                      style: const TextStyle(fontSize: 17, color: AppColors.red, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
            if (!_signUp)
              Text.rich(
                TextSpan(style: const TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.4), children: [
                  const TextSpan(text: 'By continuing you agree to our '),
                  TextSpan(text: 'Terms', style: const TextStyle(decoration: TextDecoration.underline), recognizer: _terms),
                  const TextSpan(text: ' and '),
                  TextSpan(text: 'Privacy Policy', style: const TextStyle(decoration: TextDecoration.underline), recognizer: _privacy),
                  const TextSpan(text: '.'),
                ]),
                textAlign: TextAlign.center,
              ),
          ]),
        ),
      ),
    ]);
  }

  /// "+919876543210" -> "+91 98765 43210".
  String _pretty(String e164) =>
      e164.startsWith('+91') && e164.length == 13 ? '+91 ${e164.substring(3, 8)} ${e164.substring(8)}' : e164;
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      );
}

/// Six boxes for the code. One hidden text field does the typing, so paste and auto-fill still work.
class _OtpBoxes extends StatefulWidget {
  const _OtpBoxes({super.key, required this.controller, required this.onDone});
  final TextEditingController controller;
  final VoidCallback onDone;

  @override
  State<_OtpBoxes> createState() => _OtpBoxesState();
}

class _OtpBoxesState extends State<_OtpBoxes> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _focus.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.requestFocus(),
      child: Stack(children: [
        Row(children: [
          for (var i = 0; i < 6; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 66,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _focus.hasFocus && i == text.length ? AppColors.red : AppColors.line,
                    width: _focus.hasFocus && i == text.length ? 1.6 : 1,
                  ),
                ),
                child: Text(i < text.length ? text[i] : '',
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ]),
        // The real field: invisible, but it is what the keyboard types into.
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              autofocus: true,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              onSubmitted: (_) => widget.onDone(),
            ),
          ),
        ),
      ]),
    );
  }
}
