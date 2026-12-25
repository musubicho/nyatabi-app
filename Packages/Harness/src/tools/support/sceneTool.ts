import type { UserLocation } from '../../context/location.ts';
import type { ApplePlaceSearch, Env, FootprintRequest, LedgerReader, ToolOutcome } from '../../ports.ts';
import type { NearbyBackend, NearbyRequest } from '../nearby.ts';
import type { AttachablePlace } from './turnPlaces.ts';
import type { ToolDefinition } from './types.ts';

export interface TurnPlace {
  ref: number;
  placeId: string;
  name: string;
  address?: string;
  latitude: number;
  longitude: number;
  distanceM: number;
}

// A stay from the footprint, with the refs of the places near it.
export interface TurnStay {
  start: number;
  end: number;
  area?: string;
  refs: number[];
}

export interface TurnState {
  nearbySearched: boolean;
  locationRequest?: Promise<UserLocation>;
  // The places this message's nearby search or footprint recall showed, so a pick card can offer them by ref.
  nearby?: { backend: NearbyBackend; center?: { latitude: number; longitude: number }; places: TurnPlace[]; stays?: TurnStay[] };
  // What a proposal in this message can attach by place.ref: places on earlier cards, then the ones this message shows.
  places?: AttachablePlace[];
  // The next ref this message hands out.
  nextRef?: number;
  // The next ref for places on a card the user sees (search and footprint results).
  nextCardRef?: number;
  // Refs get_current_location gave its nearby places.
  sharedRefs?: number[];
  // Recovering pending calls from an earlier session: a ref the new list lacks attaches nothing instead of failing the card.
  recovering?: boolean;
}

export interface ToolContext {
  reader: LedgerReader;
  env: Env;
  conversationId: string;
  runId: string;
  ledgerId: string | null;
  signal: AbortSignal;
  sha256?: (text: string) => string;
  toolCallId: string;
  location?: UserLocation;
  host: {
    requestLocation?(toolCallId: string, signal: AbortSignal): Promise<UserLocation>;
    searchNearby?(request: NearbyRequest, toolCallId: string, signal: AbortSignal): Promise<unknown>;
    searchApplePlaces?(request: ApplePlaceSearch, toolCallId: string, signal: AbortSignal): Promise<unknown>;
    recallFootprint?(request: FootprintRequest, toolCallId: string, signal: AbortSignal): Promise<unknown>;
  };
  turn: TurnState;
}

export interface ValidationContext {
  reader: LedgerReader;
  env: Env;
  conversationId: string;
  turn?: TurnState;
}

export interface CardContext extends ValidationContext {
  scope: 'home' | 'ledger';
  ledgerId: string | null;
}

export class ToolRejection extends Error {}

export interface SceneTool {
  definition: ToolDefinition;
  readOnly: boolean;
  run?: (args: unknown, context: ToolContext) => Promise<ToolOutcome>;
  validate?: (args: unknown, context: ToolContext) => Promise<void> | void;
  card?: (args: unknown, context: CardContext) => Promise<ToolOutcome>;
  // A successful call is the reply's last word: the turn ends without asking the model again.
  endsTurn?: boolean;
}

export const offeredTools = (tools: readonly SceneTool[], { readOnly, cloudEnabled }: { readOnly: boolean; cloudEnabled: boolean }) =>
  tools.filter(tool => (!readOnly || tool.readOnly) && (cloudEnabled || tool.definition.execution !== 'server'));
