import 'package:flutter/widgets.dart';

import '../domain/chat_models.dart';

extension AccentPalette on AppAccent {
  Color get color => switch (this) {
    AppAccent.jade => const Color(0xFF38675D),
    AppAccent.blue => const Color(0xFF316DA6),
    AppAccent.violet => const Color(0xFF7855AC),
    AppAccent.rose => const Color(0xFFB24971),
    AppAccent.amber => const Color(0xFFAA650D),
  };

  String get label => switch (this) {
    AppAccent.jade => '松绿',
    AppAccent.blue => '海蓝',
    AppAccent.violet => '藤紫',
    AppAccent.rose => '玫红',
    AppAccent.amber => '琥珀',
  };
}
