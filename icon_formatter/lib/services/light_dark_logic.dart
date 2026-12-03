import '../app/models.dart' show LucentConfig;

/// Light and dark icons: every Lucent look can make two icons (light plate for
/// day, dark plate for night).
bool supportsLightDark(LucentConfig? look) => look != null;

/// [look] with its plate set to dark or light, as the Dark/Light switch of the
/// Lucent look does. Everything else (shape, glyph, backdrop alpha) is kept.
LucentConfig lookInMode(LucentConfig look, {required bool dark}) =>
    LucentConfig()..load({...look.toJson(), 'dark': dark});
