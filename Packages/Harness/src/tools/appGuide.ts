import { appGuide } from '../app/catalog.ts';
import { inputObject, invalid, readResult } from './support/readResult.ts';
import { type SceneTool, ToolRejection } from './support/sceneTool.ts';

function topicOf(args: unknown): string {
  const { topic } = inputObject(args, ['topic']);
  if (typeof topic !== 'string' || !topic.trim()) invalid('topic is required.');
  return topic.trim();
}

export const appGuideTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'app_guide', execution: 'client', label: 'Look up Nyatabi',
    description: 'Details of Nyatabi screens, settings and features from <app_catalog>: summary, values, default, Pro, requirements and where it is in the app.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['topic'],
      properties: { topic: { type: 'string', minLength: 1, maxLength: 80, description: 'A screen, setting or operation id, or a group such as "footprint".' } },
    },
    instructions: 'Use before explaining how to use or set up Nyatabi, where something is, or what a setting does; <app_catalog> holds only ids. Current values are in <settings>. Name screens by their path in the user\'s language; never invent a screen, setting or value that app_guide does not list.',
  },
  validate: async args => {
    const validation = await readResult(() => topicOf(args));
    if ('error' in validation) throw new ToolRejection(validation.error);
  },
  run: args => readResult(() => {
    const guide = appGuide(topicOf(args));
    if ('error' in guide) invalid(guide.error);
    return guide;
  }),
};
