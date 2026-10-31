import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const read = p => readFileSync(new URL('../../' + p, import.meta.url), 'utf8');
const AI = 'windows/MeetingFlow.WinUI/Services/AI/';

// The shared core owns the system prompt and the response-quality verdict, and
// Windows calls it. A second copy in C# is one a core-only edit would skip, so
// none may grow back.
test('Windows keeps no native copy of the system prompt', () => {
  const s = read(AI + 'ConversationContextManager.cs');
  assert.match(s, /_core\.BuildSystemInstruction\(/, 'the core must still be asked for the system instruction');
  for (const name of [
    'BuildSystemInstructionNative', 'BuildSystemPrompt', 'BuildExperienceLevelGuidance', 'BuildMeetingTypeContext',
    'BuildToneVoice', 'BuildLengthGuidance', 'BuildQuestionGuidance', 'BuildNonEngineerImplementationGuard',
  ]) {
    assert.doesNotMatch(s, new RegExp(`\\b${name}\\b`), `${name} is a second copy of the core's system prompt`);
  }
});

test('Windows builds the user prompt only through the core', () => {
  const s = read(AI + 'ConversationContextManager.cs');
  assert.match(s, /_core\.BuildPromptForTurnWithReferences\(/, 'the core must still assemble the user prompt');
  assert.doesNotMatch(s, /\bBuildPromptNative\b/, 'BuildPromptNative is a second copy of the core\'s user prompt');
  assert.doesNotMatch(s, /BuildPrompt\([^)]*AdaptiveResponsePolicy\?/, 'the core resolves the policy; a policy argument only chose a native path');
});

test('Windows keeps no native copy of the response-quality verdict', () => {
  const s = read(AI + 'ResponseQualityValidator.cs');
  assert.match(s, /CoreMethods\.ValidateResponseQuality\(/, 'the core must still produce the verdict');
  for (const name of ['ValidateNative', 'IsLikelyCutOffNative', 'StreamCheckpointNative', 'CheckSessionCoherenceNative']) {
    assert.doesNotMatch(s, new RegExp(`\\b${name}\\b`), `${name} is a second copy of the core's verdict`);
  }
});
