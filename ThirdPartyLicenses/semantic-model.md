# Local semantic embedding model

SimpleNotes uses `sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2`
(Apache-2.0), converted to Core ML with int8 per-channel weights by WristNotes.

- Upstream: https://huggingface.co/sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2
- Conversion: https://huggingface.co/Bashyfoo/paraphrase-multilingual-MiniLM-L12-v2-coreml-int8
- Pinned conversion revision: `2f5c60f0edd9bbcc9ddc4164242d7259e4bbb44e`
- Base encoder: https://huggingface.co/microsoft/Multilingual-MiniLM-L12-H384 (MIT).
- XLM-R tokenizer vocabulary: Facebook AI / fairseq (MIT).
- Model license: `SemanticModel/LICENSE` inside the application resources.

The conversion is a modified version of the upstream model. SimpleNotes adds
mask-weighted pooling, normalization, note chunking, and a Swift implementation
of the supplied Unigram tokenizer. The weights and tokenizer data are unmodified.
The tokenizer character-map traversal follows SentencePiece's normalizer
(Apache-2.0) and Darts-clone's double-array trie layout (BSD-2-Clause).

Build assets are downloaded from the pinned revision, checked against SHA-256
hashes in `scripts/semantic-model-manifest.json`, and bundled in the application.
No notes are sent to the model host or any other service. Model inference needs
macOS 15+; all other application features retain macOS 13 support.
