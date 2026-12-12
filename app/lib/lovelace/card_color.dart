// Home Assistant's default Lovelace palette (frontend, color.globals.ts).
// Keep the parser independent of Flutter for the command-line inventory.
const _palette = {
  'primary': 0x009ac7,
  'accent': 0xff9800,
  'disabled': 0xbdbdbd,
  'red': 0xf44336,
  'pink': 0xe91e63,
  'purple': 0x926bc7,
  'deep-purple': 0x6e41ab,
  'indigo': 0x3f51b5,
  'blue': 0x2196f3,
  'light-blue': 0x03a9f4,
  'cyan': 0x00bcd4,
  'teal': 0x009688,
  'green': 0x4caf50,
  'light-green': 0x8bc34a,
  'lime': 0xcddc39,
  'yellow': 0xffeb3b,
  'amber': 0xffc107,
  'orange': 0xff9800,
  'deep-orange': 0xff6f22,
  'brown': 0x795548,
  'light-grey': 0xbdbdbd,
  'grey': 0x9e9e9e,
  'dark-grey': 0x606060,
  'blue-grey': 0x607d8b,
  'black': 0x000000,
  'white': 0xffffff,
};

final _hex = RegExp(r'^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$');

/// Returns ARGB, or null to retain the native state colour.
int? cardColor(Object? value, {bool dark = false}) {
  if (value is! String || value.length > 32) return null;
  final key = value.trim().toLowerCase();
  final rgb = dark && key == 'disabled' ? 0x464646 : _palette[key];
  if (rgb != null) return 0xff000000 | rgb;
  if (!_hex.hasMatch(key)) return null;
  var hex = key.substring(1);
  if (hex.length <= 4) hex = hex.split('').map((c) => '$c$c').join();
  // CSS puts alpha last, Flutter puts it first.
  if (hex.length == 8) hex = hex.substring(6) + hex.substring(0, 6);
  return int.parse(hex.length == 6 ? 'ff$hex' : hex, radix: 16);
}
