import 'package:flutter/material.dart';

/// Parses a hex colour typed by the user: `RRGGBB`, `#RRGGBB`, `RGB` or `#RGB`
/// (the short form doubles each digit, so `#F80` is `#FF8800`). Spaces around
/// the text are ignored, case does not matter. Anything else gives null.
/// Alpha is always opaque: the pickers do not edit transparency.
Color? parseHexColor(String input) {
  var s = input.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) return null;
  return Color(int.parse('FF$s', radix: 16));
}

/// `#RRGGBB` in upper case, the form stored in the style files.
String hexOfColor(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
