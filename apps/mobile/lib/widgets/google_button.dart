import 'package:flutter/material.dart';
import '../design/brand.dart';

/// "Continue with Google" (official colour G on a white button).
class GoogleButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool loading;
  const GoogleButton({super.key, required this.onPressed, this.loading = false});
  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: loading ? null : onPressed,
    style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF3C4043), minimumSize: const Size.fromHeight(46),
      side: const BorderSide(color: Color(0xFFDADCE0)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (loading) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) else Image.asset(Brand.googleAsset, width: 18, height: 18, excludeFromSemantics: true),
      const SizedBox(width: 10),
      Flexible(child: Text(loading ? 'Connecting to Google' : 'Continue with Google', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500))),
    ]),
  );
}
