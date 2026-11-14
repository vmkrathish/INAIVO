import 'package:flutter/material.dart';
import '../design/brand.dart';

/// "Continue with Google". Google sign-in is not activated: no OAuth client exists, so the button only says so. Nothing is sent anywhere.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key});
  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: () => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Google sign-in is coming soon.'), behavior: SnackBarBehavior.floating)),
    style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF3C4043), minimumSize: const Size.fromHeight(46),
      side: const BorderSide(color: Color(0xFFDADCE0)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      Image.asset(Brand.googleAsset, width: 18, height: 18, excludeFromSemantics: true),
      const SizedBox(width: 10),
      const Flexible(child: Text('Continue with Google', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500))),
    ]),
  );
}
