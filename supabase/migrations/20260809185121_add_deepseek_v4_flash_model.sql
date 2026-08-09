-- Add the pinned OpenRouter production model to every active plan and remove
-- model identifiers that are deprecated or were never valid provider IDs.
-- Idempotent so local resets and repeated staging promotion are safe.
UPDATE public.subscription_plans
SET allowed_models = array_append(
    array_remove(
        array_remove(
            array_remove(
                array_remove(COALESCE(allowed_models, ARRAY[]::text[]), 'deepseek/deepseek-v4-flash-0731'),
                'gemini-2.0-flash'
            ),
            'gemini-3.0-flash'
        ),
        'gemini-3.0-pro'
    ),
    'deepseek/deepseek-v4-flash'
)
WHERE NOT ('deepseek/deepseek-v4-flash' = ANY(COALESCE(allowed_models, ARRAY[]::text[])));

-- Plans that already contain DeepSeek still need stale IDs removed.
UPDATE public.subscription_plans
SET allowed_models = array_remove(
    array_remove(
        array_remove(
            array_remove(allowed_models, 'deepseek/deepseek-v4-flash-0731'),
            'gemini-2.0-flash'
        ),
        'gemini-3.0-flash'
    ),
    'gemini-3.0-pro'
)
WHERE allowed_models && ARRAY[
    'deepseek/deepseek-v4-flash-0731',
    'gemini-2.0-flash',
    'gemini-3.0-flash',
    'gemini-3.0-pro'
]::text[];
