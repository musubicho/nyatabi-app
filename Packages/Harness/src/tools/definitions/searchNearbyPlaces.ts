import type { ToolDefinition } from './types.ts';

export const searchNearbyPlacesDefinition: ToolDefinition = {
  name: 'search_nearby_places',
  execution: 'client',
  label: 'Search nearby places',
  description: "Search places within 1 km (straight line) of the user's current location.",
  parameters: {
    type: 'object',
    additionalProperties: false,
    required: ['query', 'need'],
    properties: {
      query: { type: 'string', minLength: 1, maxLength: 500, description: 'Local category term in English, plus any cuisine or feature the user named.' },
      need: { type: 'string', enum: ['lookup', 'recommend'], description: 'lookup: names, addresses or distance only, with no filters. recommend: the user wants good, popular or well-rated places, or states any filter below (rating, reviews, open now, sort).' },
      minRating: { type: 'number', minimum: 0, maximum: 5, description: 'Only an explicit rating threshold the user stated.' },
      minReviews: { type: 'integer', minimum: 0, description: 'Only an explicit review-count threshold the user stated.' },
      openNow: { type: 'boolean', description: 'Only when the user explicitly needs places open now.' },
      sortByRating: { type: 'boolean', description: 'Only when the user explicitly asks to rank by rating.' },
    },
  },
  instructions: `Use for places near the user's current location. It needs a fresh <user_location>; without one, call get_current_location first. For a named area or a destination elsewhere, do not use it.
Set minRating, minReviews, openNow or sortByRating only when the user states that condition; never infer them from words like "good" or "tasty". The user's language does not imply a cuisine.
One search per user message. For a result with a Google Maps summary, follow its note: the app shows the summary itself. Otherwise recommend at most 3 places from eligible and cite each as [ref] right after its name. State only ratings, review counts, hours and descriptions the result contains; a Google summary is the provider's claim. If eligible is empty, say this search returned no matching places, not that none exist. For pro_required or quota_exceeded, tell the user plainly and do not search again with looser conditions unless they ask. Results are read-only; add a place to plans only after the user asks.`,
};
