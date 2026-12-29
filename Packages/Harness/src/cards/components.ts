// The components a card can use. Each name is a global in the card runtime holding its tag, so <Section> compiles to h(Section, …).
export const COMPONENT_NAMES = [
  'Section', 'Row', 'Text', 'Note', 'Setting', 'Toggle', 'Picker', 'Stepper', 'TextField', 'DatePicker', 'Button', 'OpenScreen', 'Submit',
  'Footer', 'Stats', 'Money', 'ExpenseRow', 'Chart',
] as const;

export type ComponentName = typeof COMPONENT_NAMES[number];

/** Inputs a card collects on submit when they carry a name, with the value an uncontrolled one starts from. */
export const INPUT_DEFAULTS: Partial<Record<ComponentName, unknown>> = { Toggle: false, Picker: null, Stepper: 0, TextField: '', DatePicker: null };

/** The icons a card's head and a Row can show; the app maps each to its own symbol. */
export const CARD_ICONS = ['sparkle', 'settings', 'footprint', 'battery', 'wallet', 'stats', 'live-activity', 'widgets', 'calendar', 'map', 'pin',
  'rain', 'backup', 'privacy', 'memory', 'ledger', 'clock', 'lock', 'language', 'suitcase'] as const;
