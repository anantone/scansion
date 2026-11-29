# frozen_string_literal: true

#
# accents.rb — accents de phrase (groupes rythmiques, ˈ) et accents
# secondaires de mots (ˌ), par-dessus le gem scansion et phonemizer_ffi.
#
# Modèle (règles de Delattre, encodées) :
#   1. Deux couches d'accent : chaque GROUPE rythmique porte un accent (ˈ,
#      « accent de phrase ») sur sa dernière syllabe accentuable ; et chaque
#      MOT plein porte un accent interne (ˌ, « accent secondaire ») sur sa
#      propre dernière syllabe accentuable.
#   2. Une syllabe au noyau schwa (e caduc restauré, /ə/) — ou un simple
#      glide — ne porte jamais l'accent : il retombe sur la syllabe
#      accentuable précédente.
#   3. Groupes (Delattre) : un groupe rythmique est un groupe de sens — un
#      mot plein avec ses déterminants, nombres, clitiques, auxiliaire ou
#      modal, adverbe et négation. Frontières : après chaque ponctuation ;
#      avant une conjonction ou un relatif ; avant une préposition ou un
#      déterminant qui suit un mot plein (« combinaisons | de tubes », « je
#      nourrirai | ma gorge ») ; après la négation (« n'est pas | oubliée »).
#      En mode CONTEMPORAIN, deux mots pleins se séparent aussi (« reflets |
#      dérisoires »). Un groupe d'une syllabe rejoint son voisin à travers la
#      plus faible de ses frontières (« un premier fond », « goût du sang »).
#      Aucune frontière ne tombe à l'intérieur d'un mot. Voir
#      docs/scansion_rules.txt, 3.3.
#      Un accent par groupe, sur sa dernière syllabe accentuable ; l'accent
#      du dernier groupe est la rime. En classique, si aucun groupe ne se
#      termine avant la césure (6//6, 4//4), une frontière y est forcée.
#
# L'alignement mot -> syllabe consomme Scansion::Result#word_spans (calculé
# par le gem lui-même, donc sans dérive) ; le matching IPA sur mot isolé
# n'est gardé qu'en repli pour les résultats non alignés (~), sans spans.
#
# Usage :
#   require "scansion/accents"
#   a = Scansion::Accents.analyze_line("Au coin du feu, dans la langueur des rêveries!")
#   puts a.render        # syllabes, frontières de groupe (|) et accents (ˈ/ˌ)
#   a.accents            # => indices 0-based des syllabes accentuées (phrase)
#   a.word_accents       # => indices 0-based des accents secondaires (mots)
#   a.warnings           # problèmes d'alignement / validation
#
# Corpus :
#   Scansion::Accents.analyze_lines(File.readlines("corpus.txt", chomp: true))

require_relative 'syllabification'
require 'phonemizer_ffi'

module Scansion
  # Accents de phrase (groupes rythmiques, ˈ) et accents secondaires de mot
  # (ˌ) pour la poésie française, par-dessus la syllabification du gem.
  # Points d'entrée : Accents.analyze_line, Accents.analyze_lines,
  # Accents.word_accents. Voir le commentaire d'en-tête du fichier pour le
  # modèle accentuel.
  module Accents
    SCHWA = 'ə'
    GLIDES = 'yɥ'

    # Characters treated as vocalic when looking for a syllable nucleus
    # (incl. nasal vowels, which espeak writes as vowel + combining tilde U+0303).
    VOYELLES = "aeiouyɑɛɔøœəãẽĩõũ\u0303"

    REGEXP_PONCTUATION = /\A[,;:.!?…—–«»"“”]\z/

    # Classes de mots fonctionnels (sans accent propre). Un groupe rythmique
    # (groupe de sens de Delattre) est un mot plein avec les mots fonctionnels
    # qui en dépendent ; voir boundary_before?.
    # « en » n'est pas dans PREPOSITIONS : pronom (« en finir ») ou
    # préposition, il a sa propre règle (frontiere_en) et reste dans PRONOMS.
    PREPOSITIONS = %w[à au aux dans par pour sur sous vers chez sans contre entre de d avec parmi envers
                      pendant durant dès devant derrière hors outre dessous dessus dedans dehors
                      avant après depuis jusqu jusque malgré selon].to_h { |w| [w, true] }.freeze
    # Nombres cardinaux : déterminants (« cent fois », « cinq ans »)
    CARDINAUX = %w[deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize
                   vingt vingts trente quarante cinquante soixante cent cents mille].freeze
    DETERMINANTS = (%w[le la les l un une du des au aux ce cet cette ces mon ton son ma ta sa mes tes ses
                       notre votre leur nos vos leurs quel quels quelle quelles quelque quelques chaque
                       tout tous toute toutes] + CARDINAUX).to_h { |w| [w, true] }.freeze
    CONJONCTIONS = %w[et ou mais donc or ni car que qu si comme puis sinon quoique quoiqu lorsque lorsqu
                      quand puisque puisqu].to_h { |w| [w, true] }.freeze
    AUXILIAIRES = %w[suis es est sommes êtes sont étais était étaient été
                     ai as a avons avez ont avais avait avaient eu eut].to_h { |w| [w, true] }.freeze
    # c/s/n : fragments élidés (c'est, s'il, n'a) — un mot fait de fragments
    # et de mots fonctionnels est fonctionnel. Démonstratifs (ça, cela,
    # celui…) : ils appellent la suite (« celui que », « ça résiste »).
    PRONOMS = %w[je j tu t il elle on nous vous ils elles me m te se s c n y en lui leur leurs ne pas plus
                 jamais rien qui quoi dont où lequel laquelle lesquels lesquelles
                 ça cela ceci celui celle ceux celles].to_h { |w| [w, true] }.freeze
    # « aucun, chacun… » seuls (pronoms) ouvrent un groupe (« qu'amer |
    # aucun s'efface ») ; même, tel, autre restent dans le groupe.
    INDEFINIS = %w[aucun aucune aucuns aucunes plusieurs autre autres même mêmes chacun chacune
                   tel telle tels telles].to_h { |w| [w, true] }.freeze
    INDEFINIS_OUVRANTS = %w[aucun aucune aucuns aucunes plusieurs chacun chacune].freeze
    MOTS_FONCTIONNELS = PREPOSITIONS.merge(DETERMINANTS).merge(CONJONCTIONS)
                                    .merge(AUXILIAIRES).merge(PRONOMS).merge(INDEFINIS).freeze
    DEMONSTRATIFS = %w[ça cela ceci celui celle ceux celles].freeze
    DEMONSTRATIFS_NEUTRES = %w[ça cela ceci].freeze

    # Adverbes collés au mot qui les suit (« très beau », « trop tard »,
    # « presque au même instant », « non pour », « ô ciel »).
    ADVERBES_ATTACHES = %w[très trop presque assez non ô bien].freeze
    # Négation postverbale : pas de frontière AVANT (« ne meurt pas », « n'y
    # font guère ») ; elle ferme le groupe verbal : frontière APRÈS
    # (« n'est pas | oubliée », « ne suis pas | celui »), sauf restrictif
    # « pas que » (« Ya pas qu'ça »). plus/jamais/moins : seulement après un
    # verbe (« ne gicle plus », mais « la nuit | plus pure »).
    NEGATIONS = %w[pas guère point rien].freeze
    NEGATIONS_APRES_VERBE = %w[plus jamais moins].freeze

    # Mode contemporain (mode: :contemporain) uniquement :
    # « alors » se comporte comme une conjonction — frontière AVANT lui, mais
    # le groupe ne se coupe pas après (« cerveau | alors que rien »).
    CONTEMP_CONJONCTIONS = %w[alors].to_h { |w| [w, true] }.freeze
    # Pronoms traités comme « pleins » côté PRÉCÉDENT (« qui | s'écoule »,
    # « rien | qui jaillisse », « à jamais | opposés »).
    CONTEMP_PRONOMS_PLEINS = %w[jamais rien leur leurs].freeze

    # Participes passés / adjectifs verbaux (terminaisons) — « la date choisie »,
    # « pris ».
    PARTICIPES = /(?:é|ée|és|ées|i|ie|is|ies|u|ue|us|ues|it|ît)s?\z/
    # Infinitif (heuristique orthographique) — « laissée frotter ».
    # -er/-ir seulement : -re entre en collision avec prêtre, frère, mère…
    INFINITIF = /\A[[:alpha:]-]+(?:er|ir)\z/
    # Après un verbe modal, -re et -oir sont aussi des infinitifs (« pu
    # être », « vais m'asseoir »).
    INFINITIF_APRES_MODAL = /\A[[:alpha:]-]+(?:er|ir|oir|re)\z/
    # Verbes modaux ou semi-auxiliaires suivis d'un infinitif : un seul groupe
    # (« peuvent taper », « semble avoir », « doit se tourner »).
    MODAUX = /\A(?:peu[xt]?|peuvent|pouv\w*|pu|pourr\w*|doi[st]|doivent|dev\w*|dû|veu[xt]|veulent|voul\w*|
               sai[st]|sav\w*|saur\w*|faut|fall\w*|sembl\w*|vais|vas|va|vont|all(?:ait|aient|ais|ons|ez)|
               fai[st]|font|fais\w*|fit|laiss\w*|os\w*|vien[st]|viennent|ven\w*)\z/x
    # Clitiques entre un modal et son infinitif (« doit se tourner »)
    CLITIQUES_OBJET = %w[se s me m te t le la les l lui leur y en nous vous].freeze
    # Locutions soudées en un seul groupe : paires de têtes de mots.
    LOCUTIONS_SANS_FRONTIERE = [%w[nulle part], %w[peu partout], %w[en tout], %w[peu près], %w[quelque chose],
                                %w[trop tard], %w[mot dire]].freeze
    # « près de », « hors du », « lors de » : prépositions composées
    PREP_COMPOSEES_DE = %w[près hors lors loin autour auprès face].freeze
    # « tant que », « ainsi qu' », « tandis que », « parce que »…
    LOCUTIONS_QUE = %w[tant tandis ainsi tel telle tels telles bien parce alors avant après pendant dès sans
                       pour afin].freeze

    # Fragments clitiques (l', j', n', c', d', m', t', s') : la « vraie » tête
    # du mot est la première partie qui n'est pas un fragment — « c'est » ->
    # est (auxiliaire, fonctionnel), « l'ombre » -> ombre (nom, PAS le
    # déterminant « l »), « n'est » -> est.
    FRAGMENTS_CLITIQUES = %w[c d j l m n s t].freeze

    # Fin de verbe fini (heuristique sans POS) : -ont, -ez, -ons, -ais, -ait,
    # -ai/-as/-a, -is/-it/-ît. Sert aux négations (« parlerai moins ») et aux
    # accents de mot (un verbe fini ne porte pas d'accent secondaire).
    TERMINAISONS_VERBE_FINI = /(?:ont|ez|ons|ais|aient|ait|ai|as|a|is|it|ît)\z/

    # Indice 0-based de la syllabe de césure selon la longueur du vers :
    # 6//6 pour l'alexandrin, 4//4 pour l'octosyllabe.
    CESURES = { 12 => 5, 8 => 3 }.freeze

    # Contexte d'une décision de frontière (voir Accents.boundary_before?) :
    # le mot courant, ses pièces, sa tête, et les têtes des voisins.
    ContexteFrontiere = Struct.new(:tokens, :i, :tok, :pcs, :head, :last, :nxt_head, :prev, :prev_head,
                                   :prev2_head, :contemporain, keyword_init: true)

    # Force d'une frontière de groupe (voir merge_monosyllables) : une
    # frontière faible cède la première quand un groupe d'une syllabe doit
    # rejoindre un voisin.
    FORCE_MOTS_PLEINS = 1 # deux mots pleins
    FORCE_SYNTAGME = 2    # déterminant, préposition, complément en de
    FORCE_PROPOSITION = 3 # conjonction, auxiliaire, relatif
    FORCE_PONCTUATION = 9 # jamais fusionnée

    # Règles de frontière de groupe, dans l'ordre où elles sont essayées.
    REGLES_FRONTIERE = %i[
      frontiere_locution frontiere_apres_negation frontiere_negation frontiere_attachee
      frontiere_modal frontiere_conjonction frontiere_auxiliaire frontiere_indefini
      frontiere_en frontiere_preposition frontiere_determinant frontiere_participe frontiere_mots_pleins
    ].freeze

    # Word token: Unicode word chars plus apostrophes (elisions: l'amour) and
    # internal hyphens (porte-parapluie).
    REGEXP_MOTS = /[\p{Word}'’-]+|[,;:.!?…—–«»"]/

    # keyword_init structs take keyword arguments only.
    # - +debut+, +fin+ : indices de la première/dernière syllabe du mot
    #   (nil pour la ponctuation ou un mot non aligné) ;
    # - +char_debut+, +char_fin+ : indices du premier/dernier caractère du
    #   token dans Analysis#text (bornes incluses, comme debut/fin) :
    #   text[t.char_debut..t.char_fin] == t.surface.
    Token = Struct.new(:surface, :kind, :debut, :fin, :char_debut, :char_fin, keyword_init: true) # kind: :word | :punct
    # hard = true : la frontière après ce groupe vient d'une ponctuation
    # (mode contemporain : la ponctuation est une frontière dure, on ne
    # recolle pas un groupe fonctionnel au suivant — « Après tout, | l'autre »)
    # force = force de la frontière APRÈS ce groupe (FORCE_*, ou
    # FORCE_PONCTUATION ; nil pour le dernier groupe du vers)
    Group = Struct.new(:tokens, :accent, :hard, :force)

    # Résultat de l'analyse accentuelle d'un vers (voir
    # Scansion::Accents.analyze_line / .analyze_lines) :
    # - +text+         : vers d'origine ;
    # - +syllables+    : syllabes IPA (sans marque d'accent) ;
    # - +tokens+       : mots et ponctuation avec leurs indices de syllabes ;
    # - +groups+       : groupes rythmiques (frontière « | », accent de phrase ˈ) ;
    # - +word_accents+ : indices des syllabes portant un accent de mot ˌ ;
    # - +beats+        : indices des syllabes portant un temps (voir temps.rb) ;
    # - +warnings+     : avertissements (ex. pas de frontière à la césure) ;
    # - +graphies+     : pour chaque syllabe, ses morceaux phonétiques avec
    #                    les lettres de +text+ qui les écrivent
    #                    (Array<Array<Scansion::Graphie>>, voir Result#graphies ;
    #                    nil si la scansion n'a pas pu aligner les lettres).
    Analysis = Struct.new(:text, :syllables, :tokens, :groups, :word_accents, :warnings, :graphies, :beats,
                          keyword_init: true) do
      # Accents de phrase (primaire, ˈ) : indice de la dernière syllabe de
      # chaque groupe rythmique.
      # @return [Array<Integer>]
      def accents
        groups.filter_map(&:accent)
      end

      # Transcription avec marques d'accent : « ˈ » = accent de phrase (fin de
      # groupe, séparée par « | »), « ˌ » = accent interne de mot.
      # Ex. « me-ˌpɛʁ-kʁi-ˈɛ |-də-su-me-ˈpje ».
      # @return [String]
      def render
        syllables.each_with_index.map do |s, i|
          marked = if groups.any? { |g| g.accent == i }
                     "ˈ#{s}" # accent de phrase (primaire)
                   elsif word_accents.to_a.include?(i)
                     "ˌ#{s}" # accent interne du mot (secondaire)
                   else
                     s
                   end
          boundary = groups.any? { |g| g.tokens.last&.fin == i }
          boundary ? "#{marked} |" : marked
        end.join('-').sub(/ \|$/, '')
      end

      # Mesures : [début, fin] (indices de syllabes) ; chaque mesure finit
      # sur son temps, la dernière garde les syllabes qui suivent le dernier
      # temps (e final).
      # @return [Array<Array(Integer, Integer)>]
      def measures
        t = beats.to_a
        return [] if t.empty? || syllables.empty?

        coupes = t[0...-1]
        ([-1] + coupes).zip(coupes + [syllables.size - 1]).map { |a, b| [a + 1, b] }
      end

      # Transcription avec les temps : « ˈ » = accent de groupe (toujours un
      # temps), « ' » = autre temps (un accent de mot sans temps n'est pas
      # marqué : il ne change rien à la lecture) ;
      # « | » = frontière de groupe, « / » = coupe de mesure qui n'est pas
      # une frontière de groupe.
      # Ex. « la-ˈmɛ /-mə-'ma /-ti-ˈne |-dɑ̃-ˈfɑ̃s ».
      # @return [String]
      def render_temps
        coupes = measures.map(&:last)[0...-1]
        syllables.each_with_index.map do |s, i|
          marked = if groups.any? { |g| g.accent == i }
                     "ˈ#{s}"
                   elsif beats.to_a.include?(i)
                     "'#{s}"
                   else
                     s
                   end
          if groups.any? { |g| g.tokens.last&.fin == i }
            "#{marked} |"
          elsif coupes.include?(i)
            "#{marked} /"
          else
            marked
          end
        end.join('-').sub(%r{ [|/]$}, '')
      end
    end

    class << self
      # Analyse accentuelle d'un poème entier (syllabification via
      # Scansion.process_lines, puis groupes rythmiques et accents de mot).
      # Le régime se règle par `mode` (:auto par défaut — détection sur une
      # 1re passe, voir Scansion.detect_mode) : :classique = césure et
      # accents de groupe classiques, aucun tirage 3.2 ; :contemporain =
      # règles de groupement 3.3 + tirage accentuel 3.2 (Scansion::Rythme)
      # appliqué à chaque vers.
      # @param lines [Array<String>] les vers
      # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
      # @return [Array<Scansion::Accents::Analysis>]
      def analyze_lines(lines, mode: :auto)
        cache = {}
        # régime résolu UNE fois, puis transmis : syllabification et accents
        # travaillent ainsi sous le même régime
        mode = Scansion.detect_mode(lines, cache: cache) if mode == :auto
        results = Scansion.process_lines(lines, mode: mode, cache: cache)
        contemporain = (mode == :contemporain)
        # cible du tirage 3.2 : mètre dominant du poème (vers contemporain) —
        # ex. un poème en octosyllabes tire les vers courts vers 8
        cible = nil
        counts = results.map(&:syllables).select(&:positive?)
        if contemporain && counts.size >= 3
          top, n = counts.tally.max_by { |_, c| c }
          # seuls les mètres pairs classiques (6, 8, 10, 12) servent de cible :
          # un vers libre tiré vers un compte impair dominant serait suspect
          cible = top if n >= 2 && n * 2 >= counts.size && (6..12).cover?(top) && top.even?
        end
        results.zip(lines).map do |res, text|
          # règle 3.2 (Scansion::Rythme) : tirage accentuel, mode contemporain
          res = Scansion::Rythme.accent_pull(text, res, cache: cache, target: cible) if contemporain
          analyze_result(res, text, contemporain: contemporain)
        end
      end

      # Analyse accentuelle d'un seul vers. En mode :contemporain, applique
      # d'abord le tirage accentuel 3.2 (Scansion::Rythme.accent_pull) ;
      # jamais en mode :classique. :auto détecte le régime sur le seul vers.
      # @param text [String] le vers
      # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
      # @return [Scansion::Accents::Analysis]
      def analyze_line(text, mode: :auto)
        cache = {}
        mode = Scansion.detect_mode([text], cache: cache) if mode == :auto
        res = Scansion.process_line(text, mode: mode, cache: cache)
        res = Scansion::Rythme.accent_pull(text, res, cache: cache) if mode == :contemporain
        analyze_result(res, text, contemporain: mode == :contemporain)
      end

      # tête du mot : première partie non clitique (« c'est » -> « est »,
      # « l'ombre » -> « ombre ») ; un mot est fonctionnel si TOUTES ses
      # parties le sont (« n'est » -> n + est)
      def head_of(tok)
        return nil unless tok.kind == :word

        pcs = pieces(tok).map(&:downcase)
        pcs.find { |p| !FRAGMENTS_CLITIQUES.include?(p) } || pcs.first
      end

      # (voir TERMINAISONS_VERBE_FINI pour l'heuristique de verbe fini)
      def finite_verb_head?(head)
        !head.nil? && head.match?(TERMINAISONS_VERBE_FINI)
      end

      # queue du mot : dernière partie non clitique (« qu'amer » -> amer,
      # « lorsqu'il » -> il, « jusqu'à » -> à) — c'est elle qui touche le mot
      # suivant
      def queue_of(tok)
        return nil unless tok.kind == :word

        pcs = pieces(tok).map(&:downcase)
        pcs.reverse.find { |p| !FRAGMENTS_CLITIQUES.include?(p) } || pcs.last
      end

      # Une frontière de groupe AVANT tokens[i] (mot) ? Modèle de Delattre :
      # un groupe rythmique est un groupe de sens — un mot plein avec ses
      # déterminants, clitiques, auxiliaire ou modal, adverbe et négation.
      # Les règles REGLES_FRONTIERE sont essayées dans l'ordre : chacune
      # renvoie une force (FORCE_*, frontière), false (pas de frontière,
      # décision finale) ou nil (ne s'applique pas). Aucune ne s'applique :
      # pas de frontière.
      # @return [Integer, false] force de la frontière, ou false
      def boundary_before?(tokens, i, contemporain: false)
        tok = tokens[i]
        return false unless tok.kind == :word
        return false if i.zero?

        ctx = boundary_context(tokens, i, contemporain)
        REGLES_FRONTIERE.each do |regle|
          decision = send(regle, ctx)
          return decision unless decision.nil?
        end
        false
      end

      def boundary_context(tokens, i, contemporain)
        tok = tokens[i]
        pcs = pieces(tok)
        nxt = tokens[i + 1]
        prev = tokens[i - 1]
        prev2 = i >= 2 ? tokens[i - 2] : nil # pas d'index négatif !
        ContexteFrontiere.new(
          tokens: tokens, i: i, tok: tok, pcs: pcs,
          head: head_of(tok).to_s, # saute les fragments clitiques (c'est -> est)
          last: pcs.last.to_s.downcase,
          nxt_head: nxt ? head_of(nxt) : nil,
          prev: prev, prev_head: prev ? queue_of(prev) : nil,
          prev2_head: prev2 ? head_of(prev2) : nil,
          contemporain: contemporain
        )
      end

      def fonctionnel?(head) = MOTS_FONCTIONNELS.key?(head.to_s)

      # le mot précédent est PLEIN (qui/jamais/rien/leur(s) comptent comme
      # pleins côté précédent)
      def prev_plein?(ctx)
        ctx.prev.kind == :word && ctx.prev_head &&
          (!fonctionnel?(ctx.prev_head) || CONTEMP_PRONOMS_PLEINS.include?(ctx.prev_head))
      end

      # le mot précédent est-il un mot fonctionnel qui appelle la suite ?
      def prev_fonctionnel?(ctx)
        ctx.prev.kind == :word && !prev_plein?(ctx)
      end

      # locutions soudées (« à peu près », « quelque chose », « lors de »,
      # « tant que »), noms propres (« Peter Pan », « le dogue Liberté »)
      def frontiere_locution(ctx)
        prev = ctx.prev_head.to_s
        return false if LOCUTIONS_SANS_FRONTIERE.include?([prev, ctx.head])
        return false if %w[de d du des].include?(ctx.head) && PREP_COMPOSEES_DE.include?(prev)
        return false if %w[que qu].include?(ctx.head) && LOCUTIONS_QUE.include?(prev)

        false if ctx.prev.kind == :word && majuscule?(ctx.tok) && !premier_mot?(ctx)
      end

      def majuscule?(tok) = tok.surface.match?(/\A\p{Lu}/)

      def premier_mot?(ctx)
        ctx.tokens[0...ctx.i].none? { |t| t.kind == :word && !t.surface.match?(/\A["“”]\z/) }
      end

      # après une négation postverbale, le groupe verbal est fermé :
      # « n'est pas | oubliée », « ne suis pas | celui » ; pas après « pas
      # que » restrictif (« Ya pas qu'ça »), ni entre deux négations
      def frontiere_apres_negation(ctx)
        return unless negation_postverbale?(ctx.tokens, ctx.i - 1)
        return false if (%w[que qu].include?(ctx.head) && !que_conjonction?(ctx)) ||
                        NEGATIONS.include?(ctx.head) || NEGATIONS_APRES_VERBE.include?(ctx.head)

        CONJONCTIONS.key?(ctx.head) ? FORCE_PROPOSITION : FORCE_SYNTAGME
      end

      # « que » suivi d'un pronom sujet est une conjonction (« n'oublie pas |
      # que je », « pas | qu'il ») ; sinon restrictif (« pas qu'ça »)
      def que_conjonction?(ctx)
        suite = ctx.pcs.drop(1).map(&:downcase)
        suite = [ctx.nxt_head.to_s.downcase] if suite.empty?
        suite.first.to_s.match?(/\A(?:je|j|tu|il|elle|on|nous|vous|ils|elles)\z/)
      end

      # pas de frontière avant une négation postverbale (« ne meurt pas »,
      # « ne gicle plus », « n'y font guère »)
      def frontiere_negation(ctx)
        false if negation_postverbale?(ctx.tokens, ctx.i)
      end

      # tokens[k] est-il une négation qui suit un verbe ? pas/guère/point/
      # rien : après n'importe quel mot ; plus/jamais/moins : après un
      # verbe fini ou dans une proposition niée (« ne … plus »)
      def negation_postverbale?(tokens, idx)
        tok = tokens[idx]
        return false unless idx.positive? && tok&.kind == :word && tokens[idx - 1].kind == :word

        head = head_of(tok).to_s.downcase
        avant = tokens[idx - 1]
        verbe = AUXILIAIRES.key?(pieces(avant).last.to_s.downcase) || finite_verb_head?(head_of(avant).to_s.downcase)
        return false if fonctionnel?(head_of(avant).to_s.downcase) && !NEGATIONS.include?(head) && !verbe
        return true if NEGATIONS.include?(head)
        return false unless NEGATIONS_APRES_VERBE.include?(head)

        verbe || proposition_niee?(tokens, idx)
      end

      # un « ne/n' » plus tôt dans la même proposition (jusqu'à la
      # ponctuation précédente)
      def proposition_niee?(tokens, idx)
        proposition = tokens[0...idx].reverse.take_while { |t| t.kind == :word }
        proposition.any? { |t| pieces(t).map(&:downcase).intersect?(%w[ne n]) }
      end

      # adverbe collé au mot suivant (« très beau », « trop tard ») ;
      # démonstratif qui appelle la suite (« ça résiste », « celui que »)
      def frontiere_attachee(ctx)
        prev = ctx.prev_head.to_s.downcase
        return unless ctx.prev.kind == :word
        # « c'est pour ça | que » : un démonstratif complément laisse passer
        # la conjonction ; « celui que », « ce que » restent soudés
        return if DEMONSTRATIFS_NEUTRES.include?(prev) && CONJONCTIONS.key?(ctx.head)

        false if ADVERBES_ATTACHES.include?(prev) || DEMONSTRATIFS.include?(prev) || prev == 'ce'
      end

      # modal + infinitif (« peuvent taper », « doit se tourner », « pu être »)
      def frontiere_modal(ctx)
        return unless ctx.prev.kind == :word && ctx.prev_head.to_s.downcase.match?(MODAUX)

        head = ctx.pcs.first.to_s.downcase
        false if CLITIQUES_OBJET.include?(head) || ctx.head.downcase.match?(INFINITIF_APRES_MODAL)
      end

      # conjonction (que, et, comme…), « alors » en contemporain ; « si »
      # adverbe après une préposition (« de si loin ») ne coupe pas
      def frontiere_conjonction(ctx)
        return false if ctx.head == 'si' && PREPOSITIONS.key?(ctx.prev_head.to_s)

        # « d'or » : complément en de, pas la conjonction « or »
        return if ctx.pcs.size > 1 && ctx.pcs.first.downcase == 'd'

        FORCE_PROPOSITION if CONJONCTIONS.key?(ctx.head) || CONJONCTIONS.key?(ctx.last) ||
                             (ctx.contemporain && CONTEMP_CONJONCTIONS.key?(ctx.head))
      end

      # auxiliaire (est, a, c'est…) : coupe après un mot plein (« Agonie
      # lente | est description »), collé à un pronom (« s'il est »)
      def frontiere_auxiliaire(ctx)
        return unless AUXILIAIRES.key?(ctx.last)

        fonctionnel?(ctx.prev_head) ? false : FORCE_PROPOSITION
      end

      # aucun, chacun… seuls ouvrent un groupe (« qu'amer | aucun s'efface »)
      def frontiere_indefini(ctx)
        FORCE_SYNTAGME if ctx.pcs.size == 1 && INDEFINIS_OUVRANTS.include?(ctx.head) && prev_plein?(ctx)
      end

      # « en » : un mot plein suivi de « en » coupe (« je prie | en
      # silence ») ; sinon préposition devant un déterminant (« en ta
      # toison ») coupe, pronom (« en finir ») ne coupe pas
      def frontiere_en(ctx)
        return unless ctx.head == 'en'
        return FORCE_SYNTAGME if prev_plein?(ctx)

        ctx.nxt_head && DETERMINANTS.key?(ctx.nxt_head) ? FORCE_SYNTAGME : false
      end

      # préposition (y compris « de » complément, séparé ou soudé :
      # « combinaisons | de tubes », « peau | d'ange ») : coupe après un mot
      # plein, collée à un mot fonctionnel (« c'est pour », « vu de si loin »)
      def frontiere_preposition(ctx)
        return unless PREPOSITIONS.key?(ctx.head) || %w[de d].include?(ctx.pcs.first.to_s.downcase)

        prev_fonctionnel?(ctx) ? false : FORCE_SYNTAGME
      end

      # déterminant : ouvre un syntagme après un mot plein (« nourrirai | ma
      # gorge », « l'ombre | les escrocs ») ; reste avec un mot fonctionnel
      # (« que le fond », « sans l'accuser »)
      def frontiere_determinant(ctx)
        return unless DETERMINANTS.key?(ctx.head)

        # « Après tout, | l'autre langage » : tout après une préposition est
        # un pronom, pas un déterminant
        if prev_fonctionnel?(ctx) &&
           !(ctx.prev_head == 'tout' && ctx.prev2_head && PREPOSITIONS.key?(ctx.prev2_head.to_s))
          return false
        end
        # « du/des » (génitif) collé à une PP infinitive (« à partir du col »)
        return false if %w[du des].include?(ctx.head) && ctx.prev2_head && PREPOSITIONS.key?(ctx.prev2_head.to_s) &&
                        ctx.prev_head.to_s.match?(INFINITIF)

        FORCE_SYNTAGME
      end

      # vers classique : un participe en -é/-i/-u après un nom ouvre un groupe
      # (« la date | choisie »), sauf nom propre capitalisé (« le dogue
      # Liberté ») ; en contemporain, frontiere_mots_pleins le couvre
      def frontiere_participe(ctx)
        return if ctx.contemporain

        FORCE_MOTS_PLEINS if prev_plein?(ctx) && !finite_verb_head?(ctx.prev_head) &&
                             !majuscule?(ctx.tok) && ctx.head.match?(PARTICIPES)
      end

      # deux mots pleins se séparent (« bile | noire », « reflets |
      # dérisoires ») ; un pronom après un mot plein ouvre un groupe
      # (« l'autre langage | te ressemble », « rien | qui jaillisse ») —
      # frontière faible : un mot d'une syllabe la fait céder
      # (merge_monosyllables : « un premier fond », « deviens vieux »)
      def frontiere_mots_pleins(ctx)
        return unless prev_plein?(ctx)
        return FORCE_PROPOSITION if %w[qui dont où].include?(ctx.head)
        # vers classique : un mot plein ne coupe pas du suivant (« la belle
        # table ronde ») ; seuls les syntagmes et propositions le font
        return unless ctx.contemporain
        return false if INDEFINIS.key?(ctx.head) # « crois même », « fois même »

        FORCE_MOTS_PLEINS
      end
      private(*REGLES_FRONTIERE, :boundary_context, :prev_plein?, :prev_fonctionnel?, :fonctionnel?,
              :majuscule?, :premier_mot?, :negation_postverbale?, :proposition_niee?, :que_conjonction?)

      # Analyse accentuelle d'un Result DÉJÀ calculé (ex. par process_line) :
      # utile aux outils en aval (gem claudel) qui réutilisent une scansion
      # existante. Public.
      # @param res [Scansion::Result] résultat de process_line/scan_line
      # @param text [String] le vers d'origine
      # @param contemporain [Boolean] applique les règles de groupement du
      #   vers contemporain (voir boundary_before?)
      # @return [Scansion::Accents::Analysis]
      def analyze_result(res, text, contemporain: false)
        warns = []
        warns << 'scansion could not align: res.aligned is false' if res.respond_to?(:aligned) && !res.aligned

        # sanitize: un backend peut émettre des apostrophes ou autres signes
        # de ponctuation dans l"IPA — on ne garde que lettres/marques IPA
        syls = res.phones.split('-').map { |s| s.strip.gsub(/[[:punct:]]/u, '') }.reject(&:empty?)
        # Sanity guard: phone segments should be 1:1 with the counted syllables
        # (CLI example: "o-kwɛ̃-dy-fø-dɑ̃-la-lɑ̃-gœʁ-de-ʁɛ-və-ʁi" = 12/12).
        if res.respond_to?(:syllables) && res.syllables != syls.size
          warns << "syllable count (#{res.syllables}) != phone segments (#{syls.size}); alignment may drift"
        end

        # tokenize the text as normalized by Scansion.normalize_input (masked
        # with same-length blanks, see tokenize): its word pieces then line up
        # 1:1 with Scansion.words_of / Result#word_spans
        tokens = tokenize(text)
        align_words(res, tokens, syls, warns)
        groups = build_groups(tokens, contemporain: contemporain)
        groups = merge_monosyllables(groups)
        # césure 6//6, 4//4 : notion du vers classique seulement
        groups = split_caesura(groups, syls) unless contemporain
        groups = merge_function_groups(groups)
        groups.each { |g| g.accent = place_accent(g, syls) }
        wacc = word_accents(tokens, syls, caesura_index(syls.size))

        analysis = Analysis.new(text: text, syllables: syls, tokens: tokens,
                                groups: groups, word_accents: wacc, warnings: warns,
                                graphies: graphies_of(res, text, syls),
                                beats: beats(tokens, syls, groups, wacc))
        analysis.warnings.concat(validate(analysis))
        analysis
      end

      private

      # Result#graphies, si elles portent bien sur +text+ et retombent sur les
      # mêmes syllabes que +syls+ (sinon nil).
      def graphies_of(res, text, syls)
        return nil unless res.respond_to?(:graphies) && res.graphies && res.text == text

        graphies = res.graphies.reject(&:empty?)
        graphies.map { |g| g.map(&:phones).join } == syls ? graphies : nil
      end

      # ---- tokenization -------------------------------------------------------

      # Tokens de +text+ avec leurs positions en caractères dans +text+. Ce
      # que normalize_input remplace par une espace est masqué par autant
      # d'espaces : mêmes tokens que tokenize(normalize_input(text)), mais
      # les positions restent celles du texte d'origine.
      def tokenize(text)
        masque = Scansion.masque(text)
        tokens = []
        masque.scan(REGEXP_MOTS) do |m|
          md = Regexp.last_match
          kind = m.match?(REGEXP_PONCTUATION) ? :punct : :word
          tokens << Token.new(surface: m, kind: kind, char_debut: md.begin(0), char_fin: md.end(0) - 1)
        end
        # nombres lus en lettres (Scansion::Nombres) : un token par mot écrit
        # (« trente et un » : 3), aux positions des chiffres
        Nombres.occurrences(text).each do |debut, fin, lettres|
          lettres.split.each { |m| tokens << Token.new(surface: m, kind: :word, char_debut: debut, char_fin: fin) }
        end
        tokens.each_with_index.sort_by { |t, i| [t.char_debut, i] }.map(&:first)
      end

      # pieces of a word token, split exactly like Scansion.words_of
      # (apostrophes and hyphens are separators: "l'accuser" -> ["l", "accuser"])
      def pieces(tok)
        tok.surface.split(/['’-]/).reject(&:empty?)
      end

      # ---- token <-> syllable alignment -----------------------------------------
      #
      # Preferred path: Result#word_spans, computed by scansion itself while
      # aligning letters to phones — exact by construction, no extra espeak call.
      #
      # Fallback (results without spans, e.g. espeak-raw fallbacks): phonemize
      # each distinct word in isolation, then greedily match its IPA
      # (schwa-stripped) against consecutive line syllables. Stripping ə absorbs
      # the main source of noise between isolated and in-line phonemization: e
      # caduc restored by scansion in context but absent in the isolated word
      # (and occasionally the reverse). Words that cannot be matched fall back to
      # a proportional split of the remaining syllables and are reported.
      #
      # Note: phonemizer_ffi is not thread-safe (global libespeak-ng state) —
      # wrap corpus-wide calls in a Mutex if you parallelize elsewhere.

      def align_words(res, tokens, syls, warns)
        return if syls.empty?

        words = tokens.select { |t| t.kind == :word }
        return if words.empty?

        spans = res.respond_to?(:word_spans) ? res.word_spans : nil
        if spans && spans.size == words.sum { |t| pieces(t).size }
          si = 0
          words.each do |tok|
            first = nil
            last = nil
            pieces(tok).each do
              sp = spans[si]
              si += 1
              next unless sp && sp[:last] >= sp[:first]

              first = sp[:first] if first.nil? || sp[:first] < first
              last = sp[:last] if last.nil? || sp[:last] > last
            end
            tok.debut = first
            tok.fin = last
          end
          return
        end

        align_words_ipa(words, syls, warns)
      end

      def align_words_ipa(words, syls, warns)
        uniq = words.map { |t| t.surface.downcase }.uniq
        ipa_list = Phonemizer.phonemize(uniq, language: 'fr-fr')
        ipa_list = [ipa_list] if ipa_list.is_a?(String) # single-word input
        ipa = uniq.zip(ipa_list).to_h

        pos = 0
        unmatched = []
        words.each_with_index do |tok, wi|
          target = norm(ipa[tok.surface.downcase])
          start  = pos
          rest_words = words.size - wi # this word + following words
          acc = ''

          if target.empty? # word that phonemizes to nothing (e.g. lone mute e)
            pos += 1 unless syls.size - pos - 1 < rest_words - 1
          else
            while pos < syls.size && (syls.size - pos - 1) >= rest_words - 1
              candidate = acc + norm(syls[pos])
              break unless target.start_with?(candidate)

              acc = candidate
              pos += 1
              break if acc == target
            end
          end

          if pos == start || (!target.empty? && acc != target)
            # no full match: share the remaining syllables proportionally
            share = [[(syls.size - pos).fdiv(rest_words).ceil, 1].max, syls.size - pos].min
            pos += share
            unmatched << tok.surface
          end
          tok.debut = start
          tok.fin   = pos - 1
        end

        warns << "unaligned words (proportional fallback): #{unmatched.uniq.join(', ')}" if unmatched.any?
      end

      def norm(str)
        str.to_s.tr(SCHWA, '').tr('-', '')
      end

      # ---- grouping ------------------------------------------------------------

      # indice 0-based de la syllabe de césure (voir CESURES), nil sinon
      def caesura_index(n)
        CESURES[n]
      end

      # Indices des syllabes portant un accent de mot (ˌ) : dernière syllabe
      # accentuable de chaque mot plein (les mots fonctionnels n'en ont pas).
      # Si +caesura+ est donné (indice de la syllabe de césure, ex. 5 pour un
      # alexandrin), un mot qui chevauche la césure y concentre son accent
      # (ictus de césure).
      # @param tokens [Array<Token>] mots avec leurs indices de syllabes
      # @param syls [Array<String>] syllabes IPA
      # @param caesura [Integer, nil] indice de la syllabe de césure
      # @return [Array<Integer>]
      def word_accents(tokens, syls, caesura = nil)
        acc = []
        tokens.each do |t|
          next unless t.kind == :word && t.debut && t.fin && t.fin >= t.debut
          next if pieces(t).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) } # mot fonctionnel
          # les verbes finis ne portent pas d’accent secondaire propre (ˌ) :
          # « font », « fondra » restent sans ˌ au milieu du groupe verbal
          next if finite_verb_head?(head_of(t))

          i = t.fin
          i -= 1 while i > t.debut && !accent_bearing?(syls[i])
          # ictus de césure : un mot coupé par la césure (4//4, 6//6) porte son
          # accent secondaire SUR la syllabe de césure, plus fort que sa finale
          # (« res|piration » -> ˌʁɛs et non ˌsjɔ̃)
          if caesura && t.debut <= caesura && caesura <= t.fin &&
             accent_bearing?(syls[caesura]) && caesura < i
            i = caesura
          end
          acc << i if accent_bearing?(syls[i])
        end
        acc.uniq
      end
      # point d'entrée documenté (voir l'en-tête du module) : public, bien que
      # défini parmi les méthodes privées
      public :word_accents

      # Un groupe rythmique (groupe de sens) se termine à chaque frontière
      # (boundary_before?) et après chaque signe de ponctuation ; chaque
      # groupe garde la force de la frontière qui le ferme (Group#force,
      # utilisée par merge_monosyllables). L'accent ira sur la dernière
      # syllabe portant un noyau du groupe.
      def build_groups(tokens, contemporain: false)
        groups = []
        current = []
        tokens.each_with_index do |tok, i|
          if tok.kind == :punct
            unless current.empty?
              groups << Group.new(current, nil, contemporain ? true : nil, FORCE_PONCTUATION)
              current = []
            end
          else
            force = current.empty? ? false : boundary_before?(tokens, i, contemporain: contemporain)
            if force
              groups << Group.new(current, nil, nil, force)
              current = []
            end
            current << tok
          end
        end
        groups << Group.new(current, nil) unless current.empty?
        groups
      end

      # Un groupe d'une seule syllabe rejoint un voisin (Delattre : un groupe
      # de sens compte rarement une syllabe) : « un premier | fond » -> un
      # groupe, « tu deviens | vieux » -> un groupe, « goût | du sang » -> un
      # groupe. Il franchit la plus faible de ses deux frontières (jamais une
      # ponctuation) ; à force égale, il rejoint le groupe suivant.
      def merge_monosyllables(groups)
        out = groups.dup
        loop do
          k = out.each_index.find { |j| out.size > 1 && syllabes_de(out[j]) == 1 && fusion_cote(out, j) }
          break if k.nil?

          if fusion_cote(out, k) == :gauche
            out[k - 1] = Group.new(out[k - 1].tokens + out[k].tokens, nil, out[k].hard, out[k].force)
            out.delete_at(k)
          else
            out[k] = Group.new(out[k].tokens + out[k + 1].tokens, nil, out[k + 1].hard, out[k + 1].force)
            out.delete_at(k + 1)
          end
        end
        out
      end

      # côté de fusion d'un groupe : :gauche, :droite ou nil (bloqué par la
      # ponctuation des deux côtés)
      def fusion_cote(groups, idx)
        gauche = idx.positive? ? groups[idx - 1].force : nil
        droite = idx < groups.size - 1 ? groups[idx].force : nil
        gauche = nil if gauche.nil? || gauche >= FORCE_PONCTUATION
        droite = nil if droite.nil? || droite >= FORCE_PONCTUATION
        return nil if gauche.nil? && droite.nil?
        return :droite if gauche.nil?
        return :gauche if droite.nil?

        return gauche < droite ? :gauche : :droite unless gauche == droite

        # à force égale, vers le voisin le plus court (« truffé d'or | en ta
        # chair »), puis vers le suivant
        syllabes_de(groups[idx - 1]) < syllabes_de(groups[idx + 1]) ? :gauche : :droite
      end

      def syllabes_de(group)
        lo = group.tokens.filter_map(&:debut).min
        hi = group.tokens.filter_map(&:fin).max
        lo && hi ? hi - lo + 1 : 0
      end

      # Un groupe composé UNIQUEMENT de mots fonctionnels (et, qui, sans, le…)
      # ne porte pas d'accent : on le fusionne dans le groupe suivant.
      def merge_function_groups(groups)
        out = groups.dup
        i = 0
        while i < out.size - 1
          # un groupe fermé par une ponctuation (hard) n'est jamais recollé
          # au suivant : « Après tout, | l'autre », « donc, | me vautrant »,
          # « elle, | image obscure »
          if all_function?(out[i]) && !out[i].hard
            out[i + 1] = Group.new(out[i].tokens + out[i + 1].tokens, nil, out[i + 1].hard, out[i + 1].force)
            out.delete_at(i)
          else
            i += 1
          end
        end
        out
      end

      def all_function?(group)
        # un verbe être/avoir ou une négation porte l'accent du groupe verbal
        # (« je ne suis pas | celui », « qui n'est pas | oubliée »)
        return false if group.tokens.any? do |t|
          t.kind == :word && (AUXILIAIRES.key?(pieces(t).last.to_s.downcase) ||
                              NEGATIONS.include?(head_of(t).to_s.downcase))
        end

        group.tokens.all? do |t|
          # « d'or » (de + nom) n'est PAS fonctionnel : « or » est ici le nom,
          # pas la conjonction — sinon le groupe « d'or » collerait au suivant
          next false if t.kind == :word && t.surface.match?(/\Ad['’]/i)

          t.kind == :punct || pieces(t).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) }
        end
      end

      # Force a group boundary at the caesura (6//6 alexandrine, 4//4 octosyllable)
      # when no punctuation already marks it: the boundary falls on the last
      # accent-bearing syllable at or before the caesura index (0-based).
      def split_caesura(groups, syls)
        c = caesura_index(syls.size)
        return groups if c.nil?

        s = c
        s -= 1 while s.positive? && (syls[s].nil? || !accent_bearing?(syls[s]))
        # une frontière de groupe (mot plein ou ponctuation) avant la cesure suffit
        return groups if groups.any? { |g| g.tokens.last&.fin && g.tokens.last.fin <= c }

        out = []
        groups.each do |g|
          cover = g.tokens.index { |t| t.debut && t.fin && t.debut <= s && t.fin >= s }
          cover = nil if cover == g.tokens.size - 1 && g.tokens.last.fin == s
          if cover && cover < g.tokens.size - 1
            out << Group.new(g.tokens[0..cover], nil, nil, FORCE_SYNTAGME)
            out << Group.new(g.tokens[(cover + 1)..], nil, g.hard, g.force)
          else
            out << g
          end
        end
        out
      end

      # ---- accent placement ----------------------------------------------------

      # Rule 2: walk back from the group's last syllable to the first
      # accent-bearing one. Group boundaries come from punctuation + caesura
      # (rule 3).
      def place_accent(group, syls)
        return nil if group.tokens.empty?

        lo = group.tokens.map(&:debut).compact.min
        hi = group.tokens.map(&:fin).compact.max
        return nil if lo.nil? || hi.nil?

        lo = [lo, 0].max
        hi = [hi, syls.size - 1].min
        return nil if lo > hi

        i = hi
        i -= 1 while i > lo && !accent_bearing?(syls[i])
        i
      end

      # noyau effectif d'une syllabe : ses caractères voyelles, mais un y/ɥ
      # initial suivi d'une autre voyelle est un glide, pas un noyau
      # ("yi" -> i ; "ty" (tu) -> y reste un noyau)
      def nucleus(syl)
        return '' if syl.nil?

        chars = syl.chars.select { |c| VOYELLES.include?(c) }
        chars.shift if chars.size > 1 && GLIDES.include?(chars.first.to_s)
        chars.join
      end

      # une syllabe porte l'accent si son noyau est une vraie voyelle
      # (ni schwa, ni glide seul)
      def accent_bearing?(syl)
        n = nucleus(syl)
        !n.empty? && n != SCHWA
      end

      # ---- validation ----------------------------------------------------------
      #
      # Alexandrines and octosyllables give a free gold standard: the last
      # syllable (rhyme) must be the accent of the last group, and a group
      # boundary near the caesura (syllable 6 of 12, 4 of 8) must carry that
      # group's accent.

      def validate(a)
        w = []
        n = a.syllables.size
        c = caesura_index(n)
        return w if c.nil?

        last = a.groups.last
        if last.nil? || last.accent != n - 1
          w << "verse #{n}: rhyme (syllable #{n}) is not the last group's accent"
        elsif !accent_bearing?(a.syllables[n - 1])
          w << "verse #{n}: rhyme syllable has no accent-bearing nucleus — suspicious elision at line end"
        end

        unless a.groups.any? { |g| g.tokens.last&.fin && g.tokens.last.fin <= c }
          w << "verse #{n}: no group boundary at the caesura (syllable #{c + 1})"
        end
        w
      end
    end
  end
end

# ---- démo -------------------------------------------------------------------

if __FILE__ == $PROGRAM_NAME
  corpus = [
    'Au coin du feu, dans la langueur des rêveries!',
    "Le jour n'est pas plus pur que le fond de ma nuit",
    'Dites, sans l’accuser de chercher un esclave,'
  ]
  Scansion::Accents.analyze_lines(corpus).each do |a|
    puts a.text
    puts "  #{a.render}   (#{a.syllables.size} syll.)"
    puts "  accents (phrase): #{a.accents.map { |i| i + 1 }.join(', ')}"
    puts "  accents (mot):    #{a.word_accents.map { |i| i + 1 }.join(', ')}"
    a.warnings.each { |w| puts "  ⚠ #{w}" }
    puts
  end
end

# Dépendance mutuelle (appels à l'exécution seulement) : chargée après la
# définition du module, et seulement si l'autre fichier ne l'a pas déjà fait,
# pour éviter l'avertissement « circular require ».
require_relative 'rythme' unless defined?(Scansion::Rythme)
require_relative 'temps'
