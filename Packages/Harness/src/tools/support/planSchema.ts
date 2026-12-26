import { text } from './schema.ts';

export const KINDS = ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'];

const planPlaceSchema = (description: string) => ({
  type: 'object',
  additionalProperties: false,
  required: ['name'],
  description,
  properties: {
    name: text('Hotel, restaurant, station or terminal name.'),
    branch: text('Branch, only as written.'),
    address: text('Address, only as written.'),
    area: text('City or district, always filled.'),
  },
});

export const planSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['kind', 'title'],
  properties: {
    kind: { type: 'string', enum: KINDS, description: 'Plan type.' },
    title: text('Flight or train number, hotel, restaurant or sight name.'),
    startDate: text('Start date yyyy-MM-dd; check-in date for lodging.'),
    startTime: text('Start time HH:mm, local time.'),
    endDate: text('End date yyyy-MM-dd; check-out date for lodging, arrival date for transport.'),
    endTime: text('End time HH:mm, local time.'),
    timeZone: text('IANA time zone of the start, when not the trip\'s.'),
    endTimeZone: text('IANA time zone of the end, when not the start\'s.'),
    confirmation: text('Flight number, seat, booking number.'),
    note: text('Other details to keep.'),
    place: planPlaceSchema('Where it is, for the map; departure for transport.'),
    endPlace: planPlaceSchema('Arrival, for transport only.'),
  },
} as const;
