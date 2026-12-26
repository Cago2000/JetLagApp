import 'game_models.dart';
import 'question_models.dart';

/// Catalog of standard cards inspired by Jet Lag: Hide & Seek / lifack.ch.
class CardCatalog {
  /// Active-duration timers (in minutes) per game size for curses that afflict
  /// Seekers for a fixed duration and automatically expire when time runs out.
  static const Map<String, ({int small, int medium, int large})>
      timedCurseDurationsMinutes = {
    'curse_gambler': (small: 20, medium: 40, large: 60),
    'curse_jammed_door': (small: 30, medium: 60, large: 180),
    'curse_right_turn': (small: 20, medium: 40, large: 60),
  };

  /// Returns the Small/Medium/Large duration tiers (in minutes) for a timed
  /// catalog curse, or `null` if [curseId] is not a timed curse.
  static ({int small, int medium, int large})? durationTiersForCurse(
    String curseId,
  ) =>
      timedCurseDurationsMinutes[curseId];

  /// Returns the concrete timer duration in minutes for [curseId] under [size],
  /// or `null` when untimed or when [size] is [GameSize.custom].
  static int? durationMinutesForCurse(String curseId, GameSize size) {
    final tiers = timedCurseDurationsMinutes[curseId];
    if (tiers == null) return null;
    return switch (size) {
      GameSize.small => tiers.small,
      GameSize.medium => tiers.medium,
      GameSize.large => tiers.large,
      GameSize.custom => null,
    };
  }

  /// Formats a duration in minutes concisely (e.g. `20m`, `1h`, `3h`, `1h 30m`).
  static String formatDurationMinutes(int minutes) {
    if (minutes <= 0) return '0m';
    if (minutes % 60 == 0) return '${minutes ~/ 60}h';
    if (minutes > 60) {
      return '${minutes ~/ 60}h ${minutes % 60}m';
    }
    return '${minutes}m';
  }

  /// Formats remaining countdown seconds as `MM:SS` or `H:MM:SS`.
  static String formatCountdownSeconds(int totalSeconds) =>
      JetLagGame.formatRoundDuration(totalSeconds, alwaysIncludeHours: false);

  static final List<HiderCard> curses = List<HiderCard>.unmodifiable(
    templates.where((c) => c.type == DeckCardType.curse),
  );

  static final Map<GameSize, List<HiderCard>> _cursesBySize = {
    for (final size in GameSize.values)
      size: List<HiderCard>.unmodifiable([
        for (final c in curses) resolveForGameSize(c, size),
      ]),
  };

  /// Returns all 24 curses adapted to [size] (resolving Small/Medium/Large
  /// tier values into single metric values, while keeping S/M/L options for
  /// [GameSize.custom]).
  static List<HiderCard> cursesForSize(GameSize size) => _cursesBySize[size]!;

  static final RegExp _parenTierPattern = RegExp(
    r'\(S:\s*([^/)]+?)\s*/\s*M:\s*([^/)]+?)\s*/\s*L:\s*([^/)]+?)\)',
  );

  static final RegExp _tierPattern = RegExp(
    r'S:\s*([^/|)]+?)\s*/\s*M:\s*([^/|)]+?)\s*/\s*L:\s*([^/|)]+?)(?=\s*(?:\)|$|[.,;]|(?:\s+[a-zA-Z])))',
  );

  /// Replaces inline `(S: a / M: b / L: c)` tier brackets in [card] with the
  /// concrete tier for [size] when [size] is Small, Medium, or Large, and
  /// attaches the matching timer duration for timed curses.
  static HiderCard resolveForGameSize(HiderCard card, GameSize size) {
    if (size == GameSize.custom) return card;
    final tierIndex = switch (size) {
      GameSize.small => 1,
      GameSize.medium => 2,
      GameSize.large => 3,
      GameSize.custom => 0,
    };

    String resolveText(String input) {
      var out = input.replaceAllMapped(
        _parenTierPattern,
        (m) => m.group(tierIndex)!.trim(),
      );
      out = out.replaceAllMapped(
        _tierPattern,
        (m) => m.group(tierIndex)!.trim(),
      );
      return out
          .replaceAll('1 losses', '1 loss')
          .replaceAll('1 hours', '1 hour')
          .replaceAll('1 minutes', '1 minute');
    }

    final resolvedDuration =
        card.durationMinutes ?? durationMinutesForCurse(card.id, size);
    return card.copyWith(
      description: resolveText(card.description),
      castingCost:
          card.castingCost == null ? null : resolveText(card.castingCost!),
      durationMinutes: resolvedDuration,
    );
  }

  static const List<HiderCard> templates = [
    HiderCard(
      id: 'bonus_2',
      name: '+2 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description:
          'Adds 2 minutes (Small) / 3 min (Med) / 5 min (Large) to your final hiding time.',
      bonusMinutes: 2,
    ),
    HiderCard(
      id: 'bonus_4',
      name: '+4 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description:
          'Adds 4 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 4,
    ),
    HiderCard(
      id: 'bonus_8',
      name: '+8 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description:
          'Adds 8 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 8,
    ),
    HiderCard(
      id: 'bonus_12',
      name: '+12 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description:
          'Adds 12 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 12,
    ),
    HiderCard(
      id: 'veto',
      name: 'Veto Question',
      type: DeckCardType.powerup,
      description:
          'Cancel the current question without answering. Seekers do not get a refund.',
    ),
    HiderCard(
      id: 'randomize',
      name: 'Randomize Question',
      type: DeckCardType.powerup,
      description:
          'Force the seekers to ask a randomly chosen question from the same category.',
    ),
    HiderCard(
      id: 'duplicate',
      name: 'Duplicate Card',
      type: DeckCardType.powerup,
      description: 'Duplicate another card currently in your hand.',
    ),
    HiderCard(
      id: 'move',
      name: 'Move',
      type: DeckCardType.powerup,
      description: 'Establish a new hiding zone within a fresh travel window.',
    ),
    // -------------------------------------------------------------------------
    // All 24 Curses from lifack.ch/cards/ (Metric units)
    // -------------------------------------------------------------------------
    HiderCard(
      id: 'curse_ransom',
      name: 'Curse of the Ransom Note',
      type: DeckCardType.curse,
      description:
          'The next question that the seekers ask must be composed of words and letters cut out of any printed material. The question must be coherent and include at least 5 words.',
      castingCost:
          'Spell out "ransom note" as a ransom note (without using this card).',
    ),
    HiderCard(
      id: 'curse_bird',
      name: 'Curse of the Bird Guide',
      type: DeckCardType.curse,
      description:
          'You have one chance to film a bird for as long as possible, up to (S: 5 / M: 10 / L: 15) minutes straight. If at any point the bird leaves the frame, your timer stops. The seekers must then film a bird for the same amount of time or longer before asking another question.',
      castingCost: 'Film a bird.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_bridge_troll',
      name: 'Curse of the Bridge Troll',
      type: DeckCardType.curse,
      description: 'The seekers must ask their next question from under a bridge.',
      castingCost:
          'Seekers must be at least (S: 1.6 km / M: 8 km / L: 48 km) from you.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_cairn',
      name: 'Curse of the Cairn',
      type: DeckCardType.curse,
      description:
          'You have one attempt to stack as many rocks on top of each other as you can in a freestanding tower. Each rock may only touch one other rock, and once added it may not be removed. Before adding another rock, the tower must stand for at least 5 seconds. Once any rock other than the base touches the ground, tell the seekers how high it last stood for 5 seconds. They must build a rock tower of the same height under the same rules before asking another question (restarting if it falls). Rocks must be found in nature and dispersed afterward.',
      castingCost: 'Build a rock tower.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_distant_cuisine',
      name: 'Curse of the Distant Cuisine',
      type: DeckCardType.curse,
      description:
          'Find a restaurant within your zone that explicitly serves food from a specific foreign country. The seekers must visit a restaurant serving food from a country that is an equal or greater distance away before asking another question.',
      castingCost: 'You must be at the restaurant.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_drained_brain',
      name: 'Curse of the Drained Brain',
      type: DeckCardType.curse,
      description:
          'Choose three questions in different categories. The seekers cannot ask those questions for the rest of your run.',
      castingCost: 'Discard your hand.',
    ),
    HiderCard(
      id: 'curse_egg_partner',
      name: 'Curse of the Egg Partner',
      type: DeckCardType.curse,
      description:
          'The seekers must acquire an egg before asking another question. This egg is treated as an official team member of the seekers. If the egg is abandoned or cracked before the end of your run, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes. Cannot be played during the endgame.',
      castingCost: 'Discard two cards.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_endless_tumble',
      name: 'Curse of the Endless Tumble',
      type: DeckCardType.curse,
      description:
          'Seekers must roll a die at least 30 meters and have it land on a 5 or a 6 before they can ask another question. The die must roll the full 30 meters unaided using only the initial throw and gravity. If the seekers accidentally hit someone with the die, you are awarded a (S: 10 / M: 20 / L: 30)-minute bonus.',
      castingCost: "Roll a die. If it's a 5 or a 6, this card has no effect.",
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_gambler',
      name: "Curse of the Gambler's Feet",
      type: DeckCardType.curse,
      description:
          'For the next (S: 20 / M: 40 / L: 60) minutes, seekers must roll a die before they take any steps in any direction. They may take that many steps before rolling again.',
      castingCost:
          "Roll a die. If it's an even number, this curse has no effect.",
    ),
    HiderCard(
      id: 'curse_hangman',
      name: 'Curse of the Hidden Hangman',
      type: DeckCardType.curse,
      description:
          'Before asking another question or boarding another form of transportation, seekers must beat the hider in a game of hangman. The hider chooses a 5-letter word (ends on correct guess or 7 wrong letters: head, body, two arms, two legs, hat) and must reply within 30 seconds. Seekers cannot challenge again for 10 minutes after a loss. After (S: 1 / M: 2 / L: 3) losses, seekers wait 10 more minutes and the curse is cleared.',
      castingCost: 'Discard 2 cards.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_impressionable_consumer',
      name: 'Curse of the Impressionable Consumer',
      type: DeckCardType.curse,
      description:
          "Seekers must enter and gain admission (if applicable) to a location or buy a product that they saw an advertisement for before asking another question. The advertisement must be found out in the world, not on a seeker's device, and must be at least 30 meters from the product or location itself.",
      castingCost: "The seekers' next question is free.",
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_jammed_door',
      name: 'Curse of the Jammed Door',
      type: DeckCardType.curse,
      description:
          'For the next (S: 30 minutes / M: 1 hour / L: 3 hours), whenever the seekers want to pass through a doorway into a building, business, train, or other vehicle, they must first roll 2 dice. If they do not roll a 7 or higher, they cannot enter that space (including through other doorways). Any given doorway can be re-attempted after (S: 5 / M: 10 / L: 15) minutes.',
      castingCost: 'Discard two cards.',
    ),
    HiderCard(
      id: 'curse_labyrinth',
      name: 'Curse of the Labyrinth',
      type: DeckCardType.curse,
      description:
          'Spend up to (S: 10 / M: 20 / L: 30) minutes drawing a solvable maze and send a photo of it to the seekers. You cannot use the internet to research maze designs. The seekers must solve the maze before asking another question.',
      castingCost: 'Draw a maze.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_lemon_phylactery',
      name: 'Curse of the Lemon Phylactery',
      type: DeckCardType.curse,
      description:
          'Before asking another question, the seekers must each find a lemon and affix it to the outermost layer of their clothes or skin. If at any point one of these lemons is no longer touching a seeker, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes. Cannot be played during the endgame.',
      castingCost: 'Discard a powerup.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_luxury_car',
      name: 'Curse of the Luxury Car',
      type: DeckCardType.curse,
      description:
          'Take a photo of a car. The seekers must take a photo of a more expensive car before asking another question.',
      castingCost: 'A photo of a car.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_mediocre_travel_agent',
      name: 'Curse of the Mediocre Travel Agent',
      type: DeckCardType.curse,
      description:
          "Choose any publicly-accessible place within (S: 400 meters / M: 400 meters / L: 800 meters) of the seekers' current location (they cannot currently be on transit). They must go there and spend at least (S: 5 / M: 5 / L: 10) minutes there before asking another question, send at least 3 vacation photos, and bring you a souvenir. If the souvenir is lost before delivery, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes.",
      castingCost:
          'Their vacation destination must be further from you than their current location.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_chalice',
      name: 'Curse of the Overflowing Chalice',
      type: DeckCardType.curse,
      description:
          'For the next three questions, you may draw (not keep) an additional card when drawing from the hider deck.',
      castingCost: 'Discard a card.',
    ),
    HiderCard(
      id: 'curse_right_turn',
      name: 'Curse of the Right Turn',
      type: DeckCardType.curse,
      description:
          'For the next (S: 20 / M: 40 / L: 60) minutes, the seekers can only turn right at any street intersection. If they reach a dead end where they cannot continue forward or turn right for another 300 meters, they may do a full 180. A right turn is any road veering to the right of the seekers.',
      castingCost: 'Discard a card.',
    ),
    HiderCard(
      id: 'curse_spotty_memory',
      name: 'Curse of Spotty Memory',
      type: DeckCardType.curse,
      description:
          'For the rest of your run, one random category of questions is disabled at all times. Roll a die when played to disable a category; it remains disabled until the next question is asked, then roll again to choose a new category (the same category can repeat).',
      castingCost: 'Discard a time bonus.',
    ),
    HiderCard(
      id: 'curse_unguided_tourist',
      name: 'Curse of the Unguided Tourist',
      type: DeckCardType.curse,
      description:
          'Send the seekers an unzoomed Google Street View image from a street within 150 meters of where they are now (parallel to the horizon, including at least one human-built structure other than a road). Without using the internet for research, they must find it in real life and send a verification photo before they can use transportation or ask another question.',
      castingCost: 'Seekers must be outside.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_uturn',
      name: 'Curse of the U-Turn',
      type: DeckCardType.curse,
      description:
          'The seekers must disembark their current mode of transportation at the next station (as long as that station is serviced by another form of transit in the next (S: 30 minutes / M: 30 minutes / L: 1 hour)).',
      castingCost:
          'Seekers must be heading the wrong way (their next station is further from you than they are).',
    ),
    HiderCard(
      id: 'curse_urban_explorer',
      name: 'Curse of the Urban Explorer',
      type: DeckCardType.curse,
      description:
          'For the rest of your run, seekers cannot ask questions when they are on transit or in a transit station.',
      castingCost: 'Discard 2 cards.',
    ),
    HiderCard(
      id: 'curse_water_weight',
      name: 'Curse of Water Weight',
      type: DeckCardType.curse,
      description:
          'The seekers must acquire and carry at least 2 liters of liquid per seeker for the rest of your run. They cannot ask another question until they have acquired the liquid (may be distributed between seekers as they see fit). If lost or abandoned afterward, the hider is awarded a (S: 30 / M: 30 / L: 60)-minute bonus.',
      castingCost: 'Seekers must be within 300 meters of a body of water.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_zoologist',
      name: 'Curse of the Zoologist',
      type: DeckCardType.curse,
      description:
          'Take a photo of a wild fish, bird, mammal, reptile, amphibian, or bug. The seekers must take a picture of a wild animal in the same category before asking another question.',
      castingCost: 'A photo of an animal.',
      blocksQuestions: true,
    ),
  ];
}
