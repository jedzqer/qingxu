import '../../chat/domain/chat_models.dart';

enum DecisionMode {
  yesno('是否'),
  choice('单选'),
  multi('多选'),
  score('评分');

  const DecisionMode(this.label);
  final String label;
}

const maxDecisionPhotos = 4;

typedef DecisionOption = ({int id, String label, String when, String whenNot});
typedef DecisionResult = ({String label, double probability});

class DecisionOutcome {
  const DecisionOutcome(this.results, {this.score});

  final List<DecisionResult> results;
  final double? score;
}

class DecisionDraft {
  const DecisionDraft({
    this.mode = DecisionMode.yesno,
    this.situation = '',
    this.question = '',
    this.yes = '',
    this.no = '',
    this.items = const [
      (id: 1, label: '', when: '', whenNot: ''),
      (id: 2, label: '', when: '', whenNot: ''),
    ],
    this.photos = const [],
  });

  final DecisionMode mode;
  final String situation;
  final String question;
  final String yes;
  final String no;
  final List<DecisionOption> items;
  final List<ChatAttachment> photos;

  Iterable<DecisionOption> get namedItems =>
      items.where((item) => item.label.trim().isNotEmpty);

  List<String> get labels => mode == DecisionMode.yesno
      ? [
          yes.trim().isEmpty ? 'yes' : yes.trim(),
          no.trim().isEmpty ? 'no' : no.trim(),
        ]
      : [for (final item in namedItems) item.label.trim()];

  DecisionDraft copyWith({
    DecisionMode? mode,
    String? situation,
    String? question,
    String? yes,
    String? no,
    List<DecisionOption>? items,
    List<ChatAttachment>? photos,
  }) => DecisionDraft(
    mode: mode ?? this.mode,
    situation: situation ?? this.situation,
    question: question ?? this.question,
    yes: yes ?? this.yes,
    no: no ?? this.no,
    items: items ?? this.items,
    photos: photos ?? this.photos,
  );
}

const defaultDecisionModel = 'typesafe/jev-1.16';

typedef DecisionSummary = ({
  int id,
  DateTime createdAt,
  DecisionMode mode,
  String question,
  int photoCount,
});

typedef DecisionRecord = ({
  DecisionSummary summary,
  DecisionDraft draft,
  DecisionOutcome outcome,
});

abstract interface class DecisionStore {
  Future<void> save(DecisionDraft draft, DecisionOutcome outcome);
  Future<List<DecisionSummary>> list();
  Future<DecisionRecord?> read(int id);
  Future<void> delete(int id);
  Future<void> clear();
}

abstract interface class DecisionClient {
  Future<DecisionOutcome> decide(DecisionDraft draft, ApiProfile profile);
}
