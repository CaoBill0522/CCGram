/// The few corner sizes and spaces the whole app is laid out with, so that
/// things of a kind look alike wherever they are. Capsules (the tab bar, folder
/// pills, reactions, count badges) are round at the ends instead, whatever their size.
abstract final class Radii {
  /// Things smaller than a fingertip: icon tiles, tags, thumbnails, keys.
  static const double small = 8;

  /// Controls: text fields, buttons, snack bars, and message bubbles by default.
  static const double medium = 12;

  /// Cards and panels: settings groups, the pinned message, sheets, dialogs.
  static const double large = 16;
}

abstract final class Space {
  /// Between the edge of the screen and what is on it.
  static const double page = 16;

  /// Between groups of things.
  static const double section = 20;
}
