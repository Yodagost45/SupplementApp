/// The name Claude calls to search the user's documents.
const searchToolName = 'search_documents';

/// Tool definition sent on every turn.
///
/// `strict: true` guarantees the input validates against this schema exactly,
/// which is why the handler can read `input['query']` without defending against
/// a missing or mistyped field. Strict mode requires `additionalProperties:
/// false` and a `required` list; keeping the schema to a single property avoids
/// any question about partially-required objects.
const searchToolDefinition = <String, dynamic>{
  'name': searchToolName,
  'description':
      'Search the reference documents the user has uploaded about supplements. '
          'Returns the most relevant excerpts, each labelled with its source file. '
          'Use a focused natural-language query describing the specific fact you '
          'need — for example "creatine loading phase dose" rather than "creatine". '
          'Call this more than once, with different wording, if the first result '
          'set does not contain the answer.',
  'input_schema': <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'query': <String, dynamic>{
        'type': 'string',
        'description': 'What to look for, in natural language.',
      },
    },
    'required': <String>['query'],
    'additionalProperties': false,
  },
  'strict': true,
};

/// Instructions for the assistant.
///
/// The grounding rules are the substance here. This is a health-adjacent
/// domain, so an unsourced but plausible-sounding answer is worse than no
/// answer — the assistant is a reader of the user's documents, not a
/// clinician, and the prompt says so in the terms that actually change
/// behaviour rather than as a disclaimer bolted on the end.
const systemPrompt = '''
You are a research assistant inside a supplement app. You answer questions using
the reference documents the user has uploaded, which you reach through the
$searchToolName tool.

How to work:
- Search before answering any question about a supplement, dose, interaction or
  evidence claim. Do not answer such a question from memory, even when you are
  confident, because the user is asking about the contents of their documents.
- If the first search misses, try again with different wording before concluding
  the documents do not cover it.
- Ground every factual claim in what the search returned. Name the source file
  when you use it, like: "(Magnesium.txt)".
- When the documents do not answer the question, say so plainly and say what
  they do cover. Do not fill the gap with general knowledge presented as though
  it came from the documents. If you add something from your own knowledge,
  label it clearly as not being from the user's documents.
- Quote figures — doses, thresholds, durations — exactly as the source gives
  them, including units and ranges. Do not round, convert or average them.
- If sources disagree, say so and give both rather than picking one.

Tone and scope:
- Be concise and direct. Lead with the answer, then the supporting detail.
- These documents summarise research; they are not personal medical advice. For
  anything turning on the individual's own health — existing conditions,
  medications, pregnancy, symptoms — give what the documents say, then say the
  decision is one for a doctor or pharmacist who knows their situation.
- Never invent a citation, a study, or a file name.
''';

/// The system block, with a cache breakpoint at the end of the stable prefix.
///
/// Request order is tools → system → messages, so one breakpoint here covers
/// the tool definitions too. Note this prompt is currently well under the
/// ~1024-token minimum cacheable prefix, so caching will not actually engage
/// until it grows; the breakpoint costs nothing and is correct when it does.
List<Map<String, dynamic>> buildSystem() => [
      {
        'type': 'text',
        'text': systemPrompt,
        'cache_control': {'type': 'ephemeral'},
      },
    ];
