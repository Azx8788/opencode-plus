import '../../domain/agent_persona.dart';
import '../../l10n/app_localizations.dart';

/// The words of an agent persona, from the ARB files (the copy is edited
/// there). [AgentPersonaId.other] has no words of its own: callers show the
/// agent's own name and no line.
extension AgentPersonaText on AgentPersona {
  /// The agent's name as its maker writes it. Brand names are not
  /// translated, so they live here and not in the ARB files;
  /// [AgentPersonaId.other] has none (callers show the agent's own name).
  String name(AppLocalizations l) => switch (id) {
    AgentPersonaId.codex => 'Codex',
    AgentPersonaId.openCode => 'OpenCode',
    AgentPersonaId.other => l.agentPersonaOtherName,
  };

  /// "by OpenAI" / "open source": who makes it.
  String makerLine(AppLocalizations l) => switch (maker) {
    AgentMaker.openai => l.agentMakerOpenAI,
    AgentMaker.openSource => l.agentMakerOpenSource,
    AgentMaker.unknown => '',
  };

  /// The card's one line, at most 28 characters; empty for [AgentPersonaId.other].
  String strength(AppLocalizations l) => switch (id) {
    AgentPersonaId.codex => l.agentPersonaCodexStrength,
    AgentPersonaId.openCode => l.agentPersonaOpenCodeStrength,
    AgentPersonaId.other => '',
  };

  /// One sentence for sheets and settings.
  String about(AppLocalizations l) => switch (id) {
    AgentPersonaId.codex => l.agentPersonaCodexAbout,
    AgentPersonaId.openCode => l.agentPersonaOpenCodeAbout,
    AgentPersonaId.other => '',
  };

  /// What a person needs to use it.
  String needs(AppLocalizations l) => switch (id) {
    AgentPersonaId.codex => l.agentPersonaCodexNeeds,
    AgentPersonaId.openCode => l.agentPersonaOpenCodeNeeds,
    AgentPersonaId.other => '',
  };
}
