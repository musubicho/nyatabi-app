import assert from 'node:assert/strict';
import { test } from 'node:test';

import { outdoorQuestions, outdoorState } from '../src/index.ts';

test('each outdoor question names the plan it asks about', () => {
  const plans = [{ title: '古宇利岛', kind: 'sight', place: '古宇利島' }, { title: 'Ghibli Museum', kind: 'sight', place: null }];
  const questions = outdoorQuestions(plans);
  assert.deepEqual(Object.keys(questions), ['p0', 'p1']);
  assert.match(questions.p0!.instructions, /p0/);
  assert.match(questions.p0!.instructions, /古宇利岛/);
  assert.match(questions.p1!.instructions, /Ghibli Museum/);
  assert.notEqual(questions.p0!.instructions, questions.p1!.instructions);
  assert.equal(outdoorState(plans).split('\n')[1], 'p1: Ghibli Museum (sight)');
});
