export type InstrumentId =
  | 'grand'
  | 'harpsichord'
  | 'churchorgan'
  | 'orchestra'
  | 'violin'
  | 'flute'
  | 'oboe'
  | 'clarinet'
  | 'bassoon'
  | 'trumpet'
  | 'horn'
  | 'trombone'
  | 'tuba'
  | 'harp'
  | 'fmpiano'
  | 'synthbrass'
  | 'synthpad'
  | 'synthlead';

export const ALL_INSTRUMENTS: readonly InstrumentId[] = [
  'grand',
  'harpsichord',
  'churchorgan',
  'orchestra',
  'violin',
  'flute',
  'oboe',
  'clarinet',
  'bassoon',
  'trumpet',
  'horn',
  'trombone',
  'tuba',
  'harp',
  'fmpiano',
  'synthbrass',
  'synthpad',
  'synthlead',
] as const;

export const INSTRUMENT_FAMILIES = [
  'Keyboards and harp',
  'Strings',
  'Woodwind',
  'Brass',
  '1980s synthesisers',
] as const;

export type InstrumentFamily = (typeof INSTRUMENT_FAMILIES)[number];

export const INSTRUMENT_TITLES: Record<InstrumentId, string> = {
  grand: 'Grand Piano',
  churchorgan: 'Church Organ',
  harpsichord: 'Harpsichord',
  orchestra: 'String Orchestra',
  violin: 'Solo Violin',
  flute: 'Flute',
  oboe: 'Oboe',
  clarinet: 'Clarinet',
  bassoon: 'Bassoon',
  trumpet: 'Trumpet',
  horn: 'French Horn',
  trombone: 'Trombone',
  tuba: 'Tuba',
  harp: 'Harp',
  fmpiano: 'FM Electric Piano',
  synthbrass: 'Synth Brass',
  synthpad: 'Synth Pad',
  synthlead: 'Synth Lead',
};

export function instrumentFamily(id: InstrumentId): InstrumentFamily {
  switch (id) {
    case 'grand':
    case 'harpsichord':
    case 'churchorgan':
    case 'harp':
      return 'Keyboards and harp';
    case 'orchestra':
    case 'violin':
      return 'Strings';
    case 'flute':
    case 'oboe':
    case 'clarinet':
    case 'bassoon':
      return 'Woodwind';
    case 'trumpet':
    case 'horn':
    case 'trombone':
    case 'tuba':
      return 'Brass';
    case 'fmpiano':
    case 'synthbrass':
    case 'synthpad':
    case 'synthlead':
      return '1980s synthesisers';
  }
}

export function isInstrumentId(value: string): value is InstrumentId {
  return value in INSTRUMENT_TITLES;
}

export function isBowed(id: InstrumentId): boolean {
  return id === 'orchestra' || id === 'violin';
}

export function isWind(id: InstrumentId): boolean {
  switch (id) {
    case 'flute':
    case 'oboe':
    case 'clarinet':
    case 'bassoon':
    case 'trumpet':
    case 'horn':
    case 'trombone':
    case 'tuba':
      return true;
    default:
      return false;
  }
}

export function isOrgan(id: InstrumentId): boolean {
  return id === 'churchorgan';
}

export function isAcoustic(id: InstrumentId): boolean {
  switch (id) {
    case 'grand':
    case 'harpsichord':
    case 'churchorgan':
    case 'orchestra':
    case 'violin':
    case 'harp':
      return true;
    default:
      return isWind(id);
  }
}

export function ignoresTouch(id: InstrumentId): boolean {
  return isOrgan(id) || id === 'harpsichord';
}

export function isEnsemble(id: InstrumentId): boolean {
  switch (id) {
    case 'orchestra':
    case 'violin':
    case 'churchorgan':
    case 'synthbrass':
    case 'synthpad':
    case 'synthlead':
      return true;
    default:
      return isWind(id);
  }
}

export function sustains(id: InstrumentId): boolean {
  return isOrgan(id) || isEnsemble(id);
}

/**
 * Where the instrument sits across the stage, from -1 (left) to 1 (right).
 * Returns null for instruments that are spread by pitch, like a piano's strings.
 */
export function stagePosition(id: InstrumentId, midi: number): number | null {
  switch (id) {
    case 'orchestra':
      return midi >= 67 ? -0.35 : midi >= 55 ? 0.1 : 0.35;
    case 'violin':
      return -0.15;
    case 'harp':
      return -0.4;
    case 'flute':
      return -0.1;
    case 'oboe':
      return 0.1;
    case 'clarinet':
      return -0.2;
    case 'bassoon':
      return 0.2;
    case 'horn':
      return -0.3;
    case 'trumpet':
      return 0.25;
    case 'trombone':
      return 0.35;
    case 'tuba':
      return 0.4;
    default:
      return null;
  }
}

/** Maps a General MIDI program number (0..127) to an InstrumentId. */
export function instrumentForProgram(program: number): InstrumentId {
  if (program >= 0 && program <= 3) return 'grand';
  if (program === 4 || program === 5) return 'fmpiano';
  if (program === 6 || program === 7) return 'harpsichord';
  if (program >= 8 && program <= 15) return 'harp';
  if (program >= 16 && program <= 23) return 'churchorgan';
  if (program >= 24 && program <= 39) return 'harp';
  if (program === 40) return 'violin';
  if (program >= 41 && program <= 44) return 'orchestra';
  if (program === 45 || program === 46) return 'harp';
  if (program >= 47 && program <= 49) return 'orchestra';
  if (program >= 50 && program <= 55) return 'synthpad';
  if (program === 56 || program === 59 || program === 61) return 'trumpet';
  if (program === 57) return 'trombone';
  if (program === 58) return 'tuba';
  if (program === 60) return 'horn';
  if (program === 62 || program === 63) return 'synthbrass';
  if ((program >= 64 && program <= 67) || program === 71) return 'clarinet';
  if (program === 68 || program === 69) return 'oboe';
  if (program === 70) return 'bassoon';
  if (program >= 72 && program <= 79) return 'flute';
  if (program >= 80 && program <= 87) return 'synthlead';
  if (program >= 88 && program <= 103) return 'synthpad';
  return 'grand';
}

export function releaseTime(midi: number, instrument: InstrumentId): number {
  switch (instrument) {
    case 'grand':
      if (midi >= 90) return 1.4;
      return midi < 48 ? 0.45 : 0.28;
    case 'fmpiano':
      return 0.22;
    case 'synthbrass':
      return 0.12;
    case 'synthpad':
      return 0.7;
    case 'synthlead':
      return 0.08;
    case 'churchorgan':
      return 0.3;
    case 'orchestra':
      return 0.4;
    case 'violin':
      return 0.22;
    case 'flute':
    case 'oboe':
    case 'clarinet':
    case 'bassoon':
    case 'trumpet':
    case 'horn':
    case 'trombone':
    case 'tuba':
      return 0.12;
    case 'harp':
      return 0.9;
    case 'harpsichord':
      return 0.1;
  }
}

export type ReverbId = 'off' | 'room' | 'hall' | 'cathedral';

export const ALL_REVERBS: readonly ReverbId[] = ['off', 'room', 'hall', 'cathedral'] as const;

export const REVERB_TITLES: Record<ReverbId, string> = {
  off: 'No reverb',
  room: 'Room',
  hall: 'Concert hall',
  cathedral: 'Cathedral',
};

export const REVERB_MIX: Record<ReverbId, number> = {
  off: 0,
  room: 0.5,
  hall: 0.7,
  cathedral: 0.9,
};
