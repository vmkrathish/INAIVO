import 'package:flutter/material.dart';
import 'privacy_policy_content.dart';
import 'privacy_policy_screen.dart';
import 'terms_content.dart';

/// The Terms & Conditions. Public, like the Privacy Policy, and built on the same page so the two look and behave alike
/// (language picker, Back to Sign in, system back); only the text differs.
class TermsScreen extends StatelessWidget {
  final PolicyLanguage initialLanguage;
  const TermsScreen({super.key, this.initialLanguage = PolicyLanguage.english});
  @override
  Widget build(BuildContext context) => PrivacyPolicyScreen(initialLanguage: initialLanguage, documentFor: termsFor);
}
