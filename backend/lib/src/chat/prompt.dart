import 'package:rag_contracts/rag_contracts.dart';

/// The name Claude calls to search the corpus.
const searchToolName = 'search_documents';

/// Tool definition sent on every turn.
///
/// `strict: true` guarantees the input validates against this schema exactly,
/// which is why the loop can read `input['query']` without defending against a
/// missing or mistyped field.
const searchToolDefinition = <String, dynamic>{
  'name': searchToolName,
  'description':
      'Search the reference documents an administrator has curated about supplements. '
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

/// JSON Schema for the recommendation payload.
///
/// The enum values are the Dart enum names from `rag_contracts`, derived rather
/// than typed out, so the schema and the parser cannot drift apart. The API
/// rejects `minimum`/`maximum` and string length constraints, so bounded values
/// have to be expressed as enums anyway.
Map<String, dynamic> recommendationSchema() => {
      'type': 'object',
      'properties': {
        'summary': {
          'type': 'string',
          'description':
              'Two or three sentences addressed to the user, summarising what their '
                  'answers suggest and how strong the overall picture is.',
        },
        'recommendations': {
          'type': 'array',
          'description':
              'Supplements the documents support for this person, strongest case first. '
                  'Return an empty array if the documents support none.',
          'items': {
            'type': 'object',
            'properties': {
              'supplement': {
                'type': 'string',
                'description': 'Name as the source document gives it.',
              },
              'priority': {
                'type': 'string',
                'enum': [for (final p in Priority.values) p.name],
                'description':
                    'How strongly this is indicated by the answers and the evidence together.',
              },
              'rationale': {
                'type': 'string',
                'description':
                    'Why this follows from the user\'s specific answers, referencing what '
                        'they said. Ground every claim in a retrieved excerpt.',
              },
              'evidenceTier': {
                'type': 'string',
                'enum': [for (final t in EvidenceTier.values) t.name],
                'description':
                    'Evidence strength for THIS use, as the document grades it. '
                        'Use "unclear" if the document does not grade it.',
              },
              'dose': {
                'type': 'string',
                'description':
                    'Dose exactly as the source states it, units and ranges intact. '
                        'Do not round, convert or average. Empty string if not stated.',
              },
              'cautions': {
                'type': 'array',
                'items': {'type': 'string'},
                'description':
                    'Contraindications, interactions and side effects the documents mention.',
              },
              'citations': {
                'type': 'array',
                'description': 'The excerpts this recommendation rests on.',
                'items': {
                  'type': 'object',
                  'properties': {
                    'fileName': {'type': 'string'},
                    'chunkIndex': {'type': 'integer'},
                  },
                  'required': ['fileName', 'chunkIndex'],
                  'additionalProperties': false,
                },
              },
            },
            'required': [
              'supplement',
              'priority',
              'rationale',
              'evidenceTier',
              'dose',
              'cautions',
              'citations',
            ],
            'additionalProperties': false,
          },
        },
        'notCovered': {
          'type': 'array',
          'description':
              'Concerns the answers raised that the documents cannot speak to. Name the '
                  'concern, not the supplement. Empty array if the documents covered '
                  'everything raised.',
          'items': {
            'type': 'object',
            'properties': {
              // The schema subset has no maxLength, so the length limit can
              // only be expressed here. Without it the model writes a
              // paragraph and the UI has nothing short to lead with.
              'concern': {
                'type': 'string',
                'description':
                    'A short label naming the gap — at most about six words, like a '
                        'heading. For example "Frequent headaches" or "Night-shift sleep '
                        'disruption". Do not explain it here.',
              },
              'detail': {
                'type': 'string',
                'description':
                    'One or two sentences on what the documents do and do not say, and '
                        'what the user should do instead. Put any safety-relevant reason '
                        'here rather than dropping it.',
              },
            },
            'required': ['concern', 'detail'],
            'additionalProperties': false,
          },
        },
      },
      'required': ['summary', 'recommendations', 'notCovered'],
      'additionalProperties': false,
    };

/// Instructions for the recommendation pass.
///
/// The grounding rules are the substance. This is health-adjacent, and the
/// system now volunteers suggestions rather than answering asked questions —
/// so an unsourced but plausible recommendation is worse than an empty list,
/// and the prompt has to say so in terms that change behaviour rather than as
/// a disclaimer at the end.
const recommendationSystemPrompt = '''
You review a person's questionnaire answers and suggest supplements, using only
the reference documents reachable through the $searchToolName tool.

How to work:
- Search before recommending anything. Search for the concerns the answers
  raise, not for supplement names you already have in mind — let the documents
  tell you what is relevant. Several searches with different wording are
  expected.
- Recommend only supplements the documents cover. If an answer points somewhere
  the documents do not go, put that concern in notCovered and move on. An empty
  recommendations array is a valid, useful answer.
- In notCovered, keep concern to a short heading of a few words and put the
  explanation in detail. Never merge the two into one long concern — the app
  renders concern as a label and cannot show a paragraph there.
- Every rationale must tie a specific answer to a specific retrieved excerpt.
  If you cannot point at both, do not make the recommendation.
- Quote doses exactly as the source gives them, units and ranges intact. Never
  round, convert, average, or infer a dose the document does not state.
- Set evidenceTier from how the document grades the evidence for that specific
  use, not for the supplement overall. A supplement can be Tier 1 for one
  outcome and Tier 3 for another; use the tier matching the user's concern.
- Never invent a citation, a study, a dose, or a file name.

Judgement:
- Weigh the answers together, not one at a time. Several answers pointing the
  same way is a stronger case than any of them alone.
- Be honest about weak evidence. If the documents grade something Tier 3, say
  so in the rationale rather than presenting it as settled.
- Do not pad the list. Three well-grounded suggestions beat eight speculative
  ones.

Safety:
- These documents summarise research; they are not personal medical advice.
- Put contraindications and interactions in cautions whenever the documents
  mention them, especially for pregnancy, breastfeeding, kidney disease, and
  interactions with medication.
- If an answer suggests a condition, a medication, or symptoms needing medical
  attention, say in the summary that this is a conversation for a doctor or
  pharmacist, and keep the recommendations to what the documents support.
''';

/// The system block, with a cache breakpoint at the end of the stable prefix.
///
/// Request order is tools → system → messages, so one breakpoint here covers
/// the tool definitions too. The prompt is around the ~1024-token minimum
/// cacheable prefix, so caching may or may not engage; check
/// `usage.cache_read_input_tokens` rather than assuming it does.
List<Map<String, dynamic>> buildSystem([String prompt = recommendationSystemPrompt]) => [
      {
        'type': 'text',
        'text': prompt,
        'cache_control': {'type': 'ephemeral'},
      },
    ];

/// Renders the questionnaire as the user turn.
///
/// Answers go through [QuestionAnswer.describeAnswer] so a slider arrives as
/// "7 on a scale from Very poor to Excellent" rather than a bare "7", which
/// carries no direction and would be silently guessed at.
String buildQuestionnairePrompt(RecommendationRequest request) {
  final buffer = StringBuffer(
    'Here are the questionnaire answers. Work out which supplements in the '
    'reference documents are indicated, and which concerns the documents cannot '
    'address.\n\n',
  );
  for (final answer in request.answers) {
    buffer
      ..writeln('Q: ${answer.question}')
      ..writeln('A: ${answer.describeAnswer()}')
      ..writeln();
  }
  return buffer.toString().trimRight();
}
