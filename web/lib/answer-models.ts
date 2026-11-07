/** Picker order matches AIModel.selectable in the desktop apps. */
export const ANSWER_MODELS = [
  { value: "openai/gpt-6-luna", label: "GPT-6 Luna" },
  { value: "anthropic/claude-haiku-5.5", label: "Claude Haiku 5.5" },
  { value: "deepseek/deepseek-v4.1-flash", label: "DeepSeek V4.1 Flash" },
  { value: "z-ai/glm-5.3-flash", label: "GLM 5.3 Flash" },
  { value: "anthropic/claude-sonnet-5.5", label: "Claude Sonnet 5.5" },
];

export function answerModelChoices(allowedModels: string[], savedModel: string) {
  const choices = ANSWER_MODELS.map(model => ({
    ...model,
    disabled: !allowedModels.includes(model.value),
  }));
  if (!choices.some(model => model.value === savedModel)) {
    const label = savedModel === "deepseek/deepseek-v4-flash-0731"
      ? "DeepSeek V4 Flash (saved legacy model)"
      : `${savedModel} (saved model)`;
    choices.unshift({ value: savedModel, label, disabled: true });
  }
  return choices;
}
