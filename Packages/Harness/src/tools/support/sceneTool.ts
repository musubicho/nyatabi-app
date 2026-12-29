import type { UserLocation } from '../../context/location.ts';
import type { CodeHost, CodeState } from '../../modes/code/repl.ts';
import type { ApplePlaceSearch, Env, FootprintRequest, InnerCommit, LedgerReader, OperationReply, OperationRequest, ToolOutcome } from '../../ports.ts';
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
  // The chat has a file the user attached, in this message or an earlier one: scripts get FILE_CODE_LIMITS.
  attachedFiles?: boolean;
  // The scripts code mode ran in this turn.
  code?: CodeState;
  // A call made inside a tool (a script) ended the reply, so the turn stops after this result.
  endsTurn?: boolean;
  // Run once when the turn ends, whatever its outcome.
  onEnd?: (() => void)[];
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
    code?: CodeHost;
    runOperation?(request: OperationRequest, toolCallId: string, signal: AbortSignal): Promise<OperationReply>;
  };
  turn: TurnState;
  /** Commits a proposal made by a call inside this tool (a repl script); the turn fills in the conversation, run and outer call. */
  commitInner?(commit: Pick<InnerCommit, 'innerId' | 'name' | 'arguments' | 'outcome'>): Promise<{ resultJSON: string; isError: boolean; errorMessage: string | null }>;
  /** The SDK's schema check for a call made inside this tool; returns the problem, or null. */
  checkArguments?(definition: ToolDefinition, args: unknown): string | null;
  /** Shows a call made inside this tool as the current step. */
  progress?(name: string, args: unknown, toolCallId: string): void;
  /** Ends the step progress started: an error, or the rows a read returned. */
  progressEnd?(toolCallId: string, result: { content: { type: string; text: string }[]; details: { count?: number } }, isError: boolean): void;
  /** Shows the card a call made inside this tool is about to create, with its full arguments; index is its place among the cards. */
  draft?(name: string, args: unknown, toolCallId: string, index: number): Promise<void>;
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
  /** For a tool that runs other tools (repl): the tools it calls. */
  functions?: readonly SceneTool[];
  /** A card tool: its arguments stream to the client as a card draft while the model writes them. */
  drafts?: boolean;
  /** What a card tool's draft carries, from its half-written arguments, instead of the arguments pruned to its schema; null draws nothing. */
  draftArguments?: (partial: unknown) => unknown | null;
  /** Declarations a code-mode script needs besides the function itself (the card components), written after the tools object. */
  prelude?: string;
  /** A function that stands for another: the tool and arguments a call runs as instead, or null to run itself (tools.run with a card tool's operation). */
  route?: (args: unknown) => { name: string; args: unknown } | null;
  /** Its parameters, in order, can also be passed one by one: tools.run('ledger.markDone', {}) as well as tools.run({ id, args }). */
  positional?: readonly string[];
  /** Entries tools.describe answers besides the function itself (an operation id with its arguments, or the card tool that takes them). */
  describes?: () => { name: string; description: string; parameters?: Record<string, unknown>; via?: string; fixed?: Record<string, unknown> }[];
  /** For a tool that runs other tools: the card calls in its half-written arguments, in the order they create cards. */
  draft?: (partial: unknown) => { name: string; arguments: unknown }[];
}

export const offeredTools = (tools: readonly SceneTool[], { readOnly }: { readOnly: boolean }) => tools.filter(tool => !readOnly || tool.readOnly);
