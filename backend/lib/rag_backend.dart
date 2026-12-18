/// RAG backend for the supplement app.
///
/// Holds the Anthropic and Voyage credentials so they never ship inside the
/// Flutter bundle, fronts Chroma for retrieval, and is the only writer of
/// questionnaires and news articles.
library;

export 'src/auth/firebase_token_verifier.dart';
export 'src/chat/agent_loop.dart';
export 'src/chat/anthropic_client.dart';
export 'src/chat/prompt.dart';
export 'src/config.dart';
export 'src/embeddings/voyage_client.dart';
export 'src/ingest/chunker.dart';
export 'src/ingest/text_extractor.dart';
export 'src/middleware/auth.dart';
export 'src/middleware/cors.dart';
export 'src/middleware/error_handler.dart';
export 'src/responses.dart';
export 'src/router.dart';
export 'src/routes/files.dart';
export 'src/routes/me.dart';
export 'src/routes/news.dart';
export 'src/routes/questionnaires.dart';
export 'src/routes/recommend.dart';
export 'src/routes/ingest.dart';
export 'src/storage/account_type_store.dart';
export 'src/storage/chroma_store.dart';
export 'src/storage/firestore_news_store.dart';
export 'src/storage/firestore_questionnaire_store.dart';
export 'src/storage/news_store.dart';
export 'src/storage/questionnaire_store.dart';
export 'src/storage/vector_store.dart';
