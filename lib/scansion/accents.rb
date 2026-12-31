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
#      du dernier groupe est la rime. La césure (6//6, 7//7, 4//4) ne force aucune
#      frontière : un groupe peut la traverser (claudel ne la compte comme
#      position que si un groupe s'y arrête).
#
# L'alignement mot -> syllabe consomme Scansion::Resultat#etendues_mots (calculé
# par le gem lui-même, donc sans dérive) ; le matching IPA sur mot isolé
# n'est gardé qu'en repli pour les résultats non alignés (~), sans spans.
#
# Usage :
#   require "scansion/accents"
#   a = Scansion::Accents.analyser_ligne("Au coin du feu, dans la langueur des rêveries!")
#   puts a.notation        # syllabes, frontières de groupe (|) et accents (ˈ/ˌ)
#   a.accents            # => indices 0-based des syllabes accentuées (phrase)
#   a.accents_mots       # => indices 0-based des accents secondaires (mots)
#   a.avertissements     # problèmes d'alignement / validation
#
# Corpus :
#   Scansion::Accents.analyser_lignes(File.readlines("corpus.txt", chomp: true))

require_relative 'syllabification'
require 'phonemizer_ffi'

module Scansion
  # Accents de phrase (groupes rythmiques, ˈ) et accents secondaires de mot
  # (ˌ) pour la poésie française, par-dessus la syllabification du gem.
  # Points d'entrée : Accents.analyser_ligne, Accents.analyser_lignes. Voir le
  # commentaire d'en-tête du fichier pour le modèle accentuel.
  module Accents
    SCHWA = 'ə'
    GLIDES = 'yɥ'

    # Caractères tenus pour vocaliques quand on cherche le noyau d'une syllabe
    # (voyelles nasales comprises, qu'espeak écrit voyelle + tilde combinant U+0303).
    VOYELLES = "aeiouyɑɛɔøœəãẽĩõũ\u0303"

    REGEXP_PONCTUATION = /\A(?:[,;:.!?…—–«»"“”‹›()\[\]]|-+)\z/

    # Classes de mots fonctionnels (sans accent propre). Un groupe rythmique
    # (groupe de sens de Delattre) est un mot plein avec les mots fonctionnels
    # qui en dépendent ; voir frontiere_avant?.
    # « en » n'est pas dans PREPOSITIONS : pronom (« en finir ») ou
    # préposition, il a sa propre règle (frontiere_en) et reste dans PRONOMS.
    # Listes dans mots_outils.rb, partagées avec le cœur
    PREPOSITIONS = Scansion::PREPOSITIONS
    CARDINAUX = Scansion::CARDINAUX
    DETERMINANTS = Scansion::DETERMINANTS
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
    # Adverbes de quantité devant « de » : déterminants du nom qui suit
    # (« pourquoi | tant de beauté », « boit | beaucoup de vin »).
    # Pas « peu » (nom dans « du peu d'initiative ») ni « autant » (« tout autant |
    # d'émotion »), lus autrement dans les lots.
    QUANTITES_DE = %w[tant trop beaucoup assez combien tellement].freeze
    # Négation postverbale : pas de frontière AVANT (« ne meurt pas », « n'y
    # font guère ») ; elle ferme le groupe verbal : frontière APRÈS
    # (« n'est pas | oubliée », « ne suis pas | celui »), sauf restrictif
    # « pas que » (« Ya pas qu'ça »). plus/jamais/moins : seulement après un
    # verbe (« ne gicle plus », mais « la nuit | plus pure »).
    NEGATIONS = %w[pas guère point rien].freeze
    NEGATIONS_APRES_VERBE = %w[plus jamais moins].freeze

    # Mode contemporain (mode: :contemporain) uniquement : « alors » se comporte
    # comme une conjonction — frontière AVANT lui, mais le groupe ne se coupe pas
    # après (« cerveau | alors que rien »).
    CONTEMP_CONJONCTIONS = %w[alors].to_h { |w| [w, true] }.freeze
    # Mots traités comme « pleins » côté PRÉCÉDENT, dans les deux régimes
    # (prec_plein? ; « rien | qui jaillisse », « à jamais | opposés »).
    CONTEMP_PRONOMS_PLEINS = %w[jamais rien leur leurs].freeze

    # Participes passés / adjectifs verbaux (terminaisons) — « la date choisie »,
    # « pris ».
    PARTICIPES = /(?:é|ée|és|ées|i|ie|is|ies|u|ue|us|ues|it|ît)s?\z/
    # Terminaisons qu'aucun participe n'a, et que portent des noms ou des
    # adjectifs : -que/-gue (« antique », « vague »), voyelle + u (« oiseau »,
    # « peu », « bleu » ; mais « eu »), -ai/-oi (« roi », « fois », « frais »,
    # « joie » ; mais -ait/-oit, verbes), -ui sans o (« ennui », « appui » ;
    # mais « ébloui »), -nuit/-ruit sans t (« nuit », « bruit » ; mais
    # « détruit »).
    NON_PARTICIPES = /(?:[qg]ues?|[aeiouœ]u(?:es?|s|x)?|[ao]i(?:es?|s|x)?|[^o]uis?|(?:\A|[^t])[nr]uits?)\z/
    PARTICIPE_EU = /\Aeu(?:es?|s)?\z/
    # -it, -ît : verbe fini plus souvent que participe (« fuit », « fit »,
    # « doit », « apparaît ») ; frontiere_participe y coupe sans complément
    VERBE_EN_IT = /[iî]ts?\z/
    # Mots qui ouvrent le complément d'un participe (« choisie | au fond »,
    # « ami | des lois ») : prépositions, du, des, en
    OUVRE_COMPLEMENT = (PREPOSITIONS.keys + %w[du des en]).to_set.freeze
    # Adverbes en -i qui ouvrent une comparaison (« aussi bien que », « aussi
    # puissant que », « ainsi qu'un œil ») : frontiere_participe y coupe
    # sans complément quand la comparaison suit (comparaison_suit?)
    ADVERBES_COMPARATIFS = %w[ainsi aussi].freeze
    # Pronoms élidés devant un verbe (« t'oublie », « m'aime ») ; pas l', d',
    # c', articles ou prépositions le plus souvent
    PRONOMS_ELIDES = %w[j m n s t].freeze
    # Adjectifs usuels placés devant le nom (« une grande beauté ») : classe
    # fermée, formes fléchies, dans mots_outils.rb
    ADJECTIFS_ANTEPOSES = Scansion::ADJECTIFS_ANTEPOSES
    # Mots après lesquels un adjectif de ADJECTIFS_ANTEPOSES précède son nom
    AVANT_ADJECTIF = (DETERMINANTS.keys + PREPOSITIONS.keys + %w[et ou si très plus trop bien fort d l]).to_set.freeze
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
    # Clitiques qui précèdent le verbe et restent avec lui (frontiere_verbe :
    # « des ondulations | leur donna », « les flots | se brisent »).
    CLITIQUES_PREVERBAUX = (CLITIQUES_OBJET + %w[ne n]).freeze
    # Pronoms toujours sujets, qui ouvrent leur proposition après un mot
    # plein (frontiere_sujet_clitique : « les jours s'en vont | je
    # demeure ») ; pas « elle », « nous », « vous », toniques après une
    # préposition.
    SUJETS_CLITIQUES = %w[je j tu il ils on].freeze
    # Déterminants qui ouvrent un complément d'objet ou un sujet inversé
    # (frontiere_verbe_transitif) ; pas du/des/au/aux ni de, compléments
    # d'un nom (« le ciel bleu des Tropiques »).
    ARTICLES_OBJET = %w[le la les l un une mon ma mes ton ta tes son sa ses notre nos votre vos
                        ce cet cette ces].freeze
    # Fins possibles d'un verbe à la 3e personne, à l'infinitif ou au
    # participe présent (frontiere_verbe_transitif) : « sonne », « étend »,
    # « fait », « alla », « fuir », « placer », « hâtant ». Écarte ce qu'un
    # verbe conjugué ne termine pas : -s, -x, -u, -é, -i (pluriels,
    # adjectifs, participes passés, « ici », « parfois »).
    FIN_VERBALE = /(?:e|t|d|a|er|ir|re|oir)\z/
    # ... ni ces fins d'adjectif ou d'adverbe (« invisible », « électrique »,
    # « lentement »).
    FIN_NON_VERBALE = /(?:ique|ible|ment|ée)\z/
    # Adverbes courants aux fins de FIN_VERBALE (« scintille | encore une »).
    ADVERBES_FIN_VERBALE = %w[encore encor pourtant souvent autant avant maintenant ensemble presque tard
                              vite trop toute].freeze
    # Mots qui ouvrent ce qui les suit (fusion_cote : un groupe d'une syllabe
    # fait de ces mots rejoint le groupe suivant).
    MOTS_OUVRANTS = (CONJONCTIONS.keys - %w[donc or] + PREPOSITIONS.keys + CLITIQUES_PREVERBAUX +
                     %w[le la les l du des au aux ce cet cette ces mon ton son ma ta sa mes tes ses
                        notre votre nos vos]).to_h { |w| [w, true] }.freeze
    # Locutions soudées en un seul groupe : paires de têtes de mots.
    LOCUTIONS_SANS_FRONTIERE = [%w[nulle part], %w[peu partout], %w[en tout], %w[peu près], %w[quelque chose],
                                %w[trop tard], %w[mot dire], %w[entendu parler], %w[entendre parler]].freeze
    # « près de », « hors du », « lors de » : prépositions composées
    PREP_COMPOSEES_DE = %w[près hors lors loin autour auprès face].freeze
    # « tant que », « ainsi qu' », « tandis que », « parce que »…
    LOCUTIONS_QUE = %w[tant tandis ainsi tel telle tels telles bien parce alors avant après pendant dès sans
                       pour afin plutôt].freeze

    # Fragments clitiques (l', j', n', c', d', m', t', s') : la « vraie » tête
    # du mot est la première partie qui n'est pas un fragment — « c'est » ->
    # est (auxiliaire, fonctionnel), « l'ombre » -> ombre (nom, PAS le
    # déterminant « l »), « n'est » -> est.
    FRAGMENTS_CLITIQUES = %w[c d j l m n s t].freeze

    # Fin de verbe fini (heuristique sans POS) : -ont, -ez, -ons, -ais, -ait,
    # -ai/-as/-a, -is/-it/-ît. Sert aux négations (« parlerai moins ») et aux
    # accents de mot (un verbe fini ne porte pas d'accent secondaire).
    TERMINAISONS_VERBE_FINI = /(?:ont|ez|ons|ais|aient|ait|ai|as|a|is|it|ît)\z/

    # Indices SÛRS d'un verbe fini, pour la frontière sujet | verbe du vers
    # classique (frontiere_verbe, règle 3.3 f). Bien plus étroits que
    # TERMINAISONS_VERBE_FINI, qui prend aussi « nuit », « front »,
    # « chansons » : sujet inversé (« étaient-ils », « saura-t-il ») ;
    # futur en -er-/-ir- (« emplira », « jetteront ») ; passé simple en -a
    # après consonne (« enchanta », sauf -ia : « camélia ») ; imparfait en
    # -ait, hors la famille de fait, trait, lait, hait (« parfait »,
    # « portrait », « souhait »). Le -ent muet (« brillent ») se lit sur
    # l'IPA (verbe_fini_sur?).
    INVERSION_SUJET = /-(?:t-)?(?:je|tu|il|elle|on|nous|vous|ils|elles)\z/
    FUTUR = /[ei]r(?:ai|as|a|ez|ont)\z/
    PASSE_SIMPLE_A = /[^aeiouyr]a\z/
    IMPARFAIT_AIT = /ait\z/
    NOMS_EN_AIT = /(?:fait|trait|lait|hait)\z/

    # Indice 0-based de la syllabe de césure selon la longueur du vers :
    # 6//6 pour l'alexandrin, 4//4 pour l'octosyllabe, 7//7 pour le vers de 14.
    CESURES = { 14 => 6, 12 => 5, 8 => 3 }.freeze
    # Césures reconnues aussi en vers contemporain (quand un groupe s'y
    # arrête, voir l'atelier) : le vers de 14 coupé 7//7, forme du vers libre
    # moderne plus que du vers classique. Règle provisoire, à confirmer sur
    # d'autres vers de 14.
    CESURES_TOUS_REGIMES = { 14 => 6 }.freeze

    # Contexte d'une décision de frontière (voir Accents.frontiere_avant?) :
    # le mot courant, ses morceaux, sa tête, et les têtes des voisins.
    # @private
    ContexteFrontiere = Struct.new(:tokens, :i, :tok, :morceaux, :tete, :dernier, :tete_suiv, :prec, :tete_prec,
                                   :tete_prec2, :contemporain, :syllabes, keyword_init: true)

    # Force d'une frontière de groupe (voir fusionner_monosyllabes) : une
    # frontière faible cède la première quand un groupe d'une syllabe doit
    # rejoindre un voisin.
    FORCE_MOTS_PLEINS = 1 # deux mots pleins
    FORCE_SYNTAGME = 2    # déterminant, préposition, complément en de
    FORCE_PROPOSITION = 3 # conjonction, auxiliaire, relatif
    FORCE_PONCTUATION = 9 # jamais fusionnée

    # Règles de frontière de groupe, dans l'ordre où elles sont essayées.
    REGLES_FRONTIERE = %i[
      frontiere_locution frontiere_quantite frontiere_apres_negation frontiere_negation frontiere_inversion
      frontiere_sujet_clitique
      frontiere_quoi frontiere_attachee
      frontiere_modal frontiere_conjonction frontiere_auxiliaire frontiere_indefini
      frontiere_verbe frontiere_nom_apres_adjectif frontiere_verbe_transitif frontiere_objet_du_verbe
      frontiere_en frontiere_preposition frontiere_determinant
      frontiere_participe
      frontiere_mots_pleins
    ].freeze

    # Token mot : caractères de mot Unicode, plus les apostrophes (élisions :
    # l'amour) et les traits d'union internes (porte-parapluie).
    # Parenthèses et crochets : ponctuation au bord d'un mot seulement
    # (« des romans (soit », « du nôtre) ») ; « ami(e)s » reste un mot.
    # Un tiret seul (« vers - et ») est une ponctuation, comme pour le e
    # caduc (marques_pause) ; une apostrophe seule (« Ami, ’ ») n'est rien.
    REGEXP_MOTS = /[\p{Word}'’-]*\p{Word}[\p{Word}'’-]*|[,;:.!?…—–«»"“”‹›]|(?<![\p{Word}'’-])-+(?![\p{Word}'’-])|
                   (?<!\p{Word})[(\[]|[)\]](?!\p{Word})/x

    # Token d'un vers (Struct à arguments nommés) :
    # - +debut+, +fin+ : indices de la première/dernière syllabe du mot
    #   (nil pour la ponctuation ou un mot non aligné) ;
    # - +char_debut+, +char_fin+ : indices du premier/dernier caractère du
    #   token dans Analyse#texte (bornes incluses, comme debut/fin) :
    #   texte[t.char_debut..t.char_fin] == t.surface.
    # - +nature+ : :mot ou :ponct.
    Token = Struct.new(:surface, :nature, :debut, :fin, :char_debut, :char_fin, keyword_init: true)
    # dure = true : la frontière après ce groupe vient d'une ponctuation
    # (mode contemporain : la ponctuation est une frontière dure, on ne
    # recolle pas un groupe fonctionnel au suivant — « Après tout, | l'autre »)
    # force = force de la frontière APRÈS ce groupe (FORCE_*, ou
    # FORCE_PONCTUATION ; nil pour le dernier groupe du vers)
    # Un groupe rythmique : ses tokens (mots et ponctuation), son accent (indice
    # de syllabe), frontière dure, force. Une lecture imposée peut le fermer
    # DANS son dernier mot, avant un e final (« e-ki-ˈlɛ |-sə-lə-ˈkɔʁ ») :
    # +coupe+ est alors sa dernière syllabe, et le groupe suivant reçoit les
    # syllabes restantes du mot dans +report+ (Range) ; le mot reste un token
    # du premier groupe.
    Groupe = Struct.new(:tokens, :accent, :dure, :force, :coupe, :report) do
      # Dernière syllabe du groupe : +coupe+, ou celle de son dernier mot, la
      # ponctuation qui le clôt (« cuivre , ») n'ayant pas de syllabe ; nil
      # sans mot.
      def fin = coupe || tokens.reverse_each.find(&:fin)&.fin

      # Première syllabe du groupe (+report+ compris) ; nil sans mot.
      def debut = report&.first || tokens.find(&:debut)&.debut

      # Nombre de syllabes du groupe (signature rythmique).
      def taille
        n = tokens.sum { |t| t.debut && t.fin ? t.fin - t.debut + 1 : 0 }
        n -= tokens.reverse_each.find(&:fin).fin - coupe if coupe
        n + (report&.size || 0)
      end
    end

    # Ponctuation qui fait pause après un e posttonique (coupe lyrique,
    # Analyse#mesures).
    PAUSE_LYRIQUE = /[,;:.!?…—–()«»"]/

    # Résultat de l'analyse accentuelle d'un vers (voir
    # Scansion::Accents.analyser_ligne / .analyser_lignes) :
    # - +texte+        : vers d'origine ;
    # - +syllabes+     : syllabes IPA (sans marque d'accent) ;
    # - +tokens+       : mots et ponctuation avec leurs indices de syllabes ;
    # - +groupes+      : groupes rythmiques (frontière « | », accent de phrase ˈ) ;
    # - +accents_mots+ : indices des syllabes portant un accent de mot ˌ ;
    # - +temps+        : indices des syllabes portant un temps (voir temps.rb) ;
    # - +avertissements+ : avertissements (ex. rime hors de l'accent final) ;
    # - +graphies+     : pour chaque syllabe, ses morceaux phonétiques avec
    #                    les lettres de +texte+ qui les écrivent
    #                    (Array<Array<Scansion::Graphie>>, voir Resultat#graphies ;
    #                    nil si la scansion n'a pas pu aligner les lettres) ;
    # - +regime+       : :classique ou :contemporain, le régime sous lequel le
    #                    vers a été analysé (nil si inconnu) ;
    # - +diction+      : indices des syllabes portant un accent de diction ˌ
    #                    (diction.rb), nil hors de Scansion.avec_diction.
    Analyse = Struct.new(:texte, :syllabes, :tokens, :groupes, :accents_mots, :avertissements, :graphies, :temps,
                         :regime, :diction, keyword_init: true) do
      # Accents de phrase (primaire, ˈ) : indice de la dernière syllabe
      # accentuable de chaque groupe rythmique.
      # @return [Array<Integer>]
      def accents
        groupes.filter_map(&:accent)
      end

      # Transcription avec marques d'accent : « ˈ » = accent de phrase (fin de
      # groupe, séparée par « | »), « ˌ » = accent interne de mot.
      # Ex. « me-ˈpɛ-ʁə |-kʁi-ˈɛ |-də-su-me-ˈpje ».
      # @return [String]
      def notation
        syllabes.each_with_index.map do |s, i|
          marked = if groupes.any? { |g| g.accent == i }
                     "ˈ#{s}" # accent de phrase (primaire)
                   elsif accents_mots.to_a.include?(i)
                     "ˌ#{s}" # accent interne du mot (secondaire)
                   else
                     s
                   end
          boundary = groupes.any? { |g| g.fin == i }
          boundary ? "#{marked} |" : marked
        end.join('-').sub(/ \|$/, '')
      end

      # Mesures : [début, fin] (indices de syllabes) ; chaque mesure finit
      # sur son temps (règle 3.5 e), la dernière garde les syllabes qui
      # suivent le dernier temps (e final). Le e posttonique d'un mot ouvre
      # la mesure suivante (coupe enjambante : « ˈtʁu / blə-ˈpa ») sauf
      # devant une pause (coupe lyrique : « ˈʁo-zə, / »).
      # En vers contemporain (règle 3.5 f, à l'essai), ce e va à la plus
      # courte de ses deux mesures voisines, et reste avec son mot à
      # égalité : « la-ˈpɔʁ-tə / ki-sə-ˈfɛʁm » (2 avant, 3 après : il reste),
      # « də-la-ˈta / blə-ˈʁɔ̃d » (3 avant, 1 après : il ouvre la suivante).
      # +equilibre: false+ rend les mesures d'accent à accent, sans cette
      # règle (celles du vers classique).
      # +diction+ : les accents de diction (diction.rb) comptent aussi comme
      # temps (mesures fines, que claudel compte en partie, poids_diction).
      # Les mesures fines vont toujours d'accent à accent (la règle 3.5 f
      # ne les touche pas) : là où un e reste avec son mot, elles ne
      # tombent plus dans les mesures des groupes. Sans accent de diction
      # dans le vers, ce sont les mesures des groupes.
      # Calculées une fois par analyse, comme #sons (tant que +syllabes+,
      # +tokens+, +temps+ et +diction+ restent les mêmes objets), et gelées :
      # qui note le rythme d'un poème les relit une dizaine de fois par vers.
      # @return [Array<Array(Integer, Integer)>]
      def mesures(diction: false, equilibre: true)
        memo = @mesures
        unless memo && memo[0].equal?(syllabes) && memo[1].equal?(tokens) && memo[2].equal?(temps) &&
               memo[3].equal?(self.diction)
          memo = [syllabes, tokens, temps, self.diction, *calculer_mesures].freeze
          @mesures = memo unless frozen?
        end
        return memo[5] if diction

        memo[equilibre ? 4 : 6]
      end

      private

      # [mesures des groupes, mesures fines, mesures des groupes d'accent à
      # accent]. Les premières et les dernières sont les mêmes hors du vers
      # contemporain, ou quand la règle 3.5 f ne déplace aucun e ; les
      # mesures fines sont celles des groupes quand aucun accent de diction
      # ne s'ajoute aux temps.
      def calculer_mesures
        forts = temps.to_a
        fins = (forts | diction.to_a).sort
        toks = nil # mots et ponctuation dans l'ordre du vers : triés une fois, au besoin
        decouper = lambda do |t, equilibre|
          next [].freeze if t.empty? || syllabes.empty?

          toks ||= tokens.each_with_index.sort_by { |tok, k| [tok.char_debut.to_i, k] }.map(&:first)
          coupes = (equilibre ? coupes_equilibrees(t, toks) : t[0...-1].map { |i| coupe_de_mesure(i, toks) }).uniq
          ([-1] + coupes).zip(coupes + [syllabes.size - 1]).filter_map { |a, b| [a + 1, b].freeze if b > a }.freeze
        end
        d_accent = decouper.call(forts, false)
        groupes = regime == :contemporain ? decouper.call(forts, true) : d_accent
        groupes = d_accent if groupes == d_accent
        [groupes, fins == forts ? groupes : decouper.call(fins, false), d_accent]
      end

      # Le e posttonique du temps +i+ : [fin du mot, une pause suit ?] quand
      # le reste du mot n'est que e posttoniques, nil sinon (le temps est la
      # dernière syllabe de son mot, ou tombe plus tôt dans le mot :
      # « e-ˈly-ti-li-ˈze), », accent d'insistance marqué à la main).
      # @param toks [Array<Token>] les tokens dans l'ordre du vers
      def e_posttonique(i, toks)
        k = toks.index { |t| t.debut && t.fin && t.debut <= i && i <= t.fin }
        return if k.nil? || toks[k].fin == i
        return unless syllabes[(i + 1)..toks[k].fin].all? { |s| s.end_with?(SCHWA) }

        suivant = toks[k + 1]
        [toks[k].fin, suivant&.nature == :ponct && suivant.surface.match?(PAUSE_LYRIQUE)]
      end

      # Dernière syllabe de la mesure qui finit sur le temps +i+ : le temps
      # lui-même, ou la fin de son mot si une pause suit un e posttonique
      # (coupe lyrique : « ˈʁo-zə, »).
      def coupe_de_mesure(i, toks)
        fin, pause = e_posttonique(i, toks)
        pause ? fin : i
      end

      # Règle 3.5 f (vers contemporain, à l'essai depuis le 2026-12-31) :
      # dernière syllabe de chaque mesure, sauf la dernière du vers. Devant
      # une pause le e reste (coupe lyrique) ; une fin de groupe mise à la
      # main avant le e (« ˈno | tʁə ») est gardée ; sinon le e va à la plus
      # courte des deux mesures, celle d'avant (de la coupe précédente au
      # temps) ou celle d'après (du e au temps suivant), et reste avec son
      # mot à égalité.
      def coupes_equilibrees(temps, toks)
        debut = 0
        temps.each_cons(2).map do |i, suivant|
          fin, pause = e_posttonique(i, toks)
          coupe = if fin.nil? then i
                  elsif pause then fin
                  elsif groupes.any? { |g| g.fin == i } then i
                  else i - debut + 1 <= suivant - fin ? fin : i
                  end
          debut = coupe + 1
          coupe
        end
      end

      public

      # Transcription de lecture : « ˈ » sur chaque syllabe accentuée en
      # lisant (accents de groupe et autres temps), « | » entre les groupes.
      # Les mesures s'en déduisent (chacune finit sur son ˈ).
      # Ex. « la-mɛ-mə-ma-ti-ˈne |-dɑ̃-ˈfɑ̃s ». Avec les accents de
      # diction (diction.rb), « ˌ » les marque : « la-ˌmɛ-mə-ˌma-ti-ˈne |… ».
      # @return [String]
      def notation_temps
        accentuees = temps.to_a | accents
        syllabes.each_with_index.map do |s, i|
          marked = if accentuees.include?(i) then "ˈ#{s}"
                   elsif diction.to_a.include?(i) then "ˌ#{s}"
                   else s
                   end
          groupes.any? { |g| g.fin == i } ? "#{marked} |" : marked
        end.join('-').sub(/ \|$/, '')
      end
    end

    class << self
      # Analyse accentuelle d'un poème entier (syllabification via
      # Scansion.traiter_lignes, puis groupes rythmiques et accents de mot).
      # Le régime se règle par `mode` (:auto par défaut — détection sur une
      # 1re passe, voir Scansion.detecter_mode) : :classique = ictus de
      # césure, aucun tirage 3.2 ; :contemporain =
      # règles de groupement 3.3 + tirage accentuel 3.2 (Scansion::Rythme)
      # appliqué à chaque vers.
      # @param lines [Array<String>] les vers
      # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
      # @param registre [Symbol] :soutenu (défaut) ou :parle (vers contemporain
      #   au ton de la conversation, règle 1.2 c)
      # @param transcriptions [Hash{Integer => String}] lectures imposées :
      #   indice du vers -> syllabes séparées par « - » ; sans tirage. Si la
      #   lecture porte des marques (Scansion.marques_lecture), « | » coupe
      #   les groupes et « ˈ » place leurs accents (les autres ˈ sont des
      #   temps) ; sans marques, groupes et accents en sont recalculés
      # @param nombres [Symbol, nil] lecture des nombres en chiffres
      #   (Scansion::Nombres) : :prudente (défaut, textes récoltés) ou :tous
      #   (poème tapé par son auteur : appels de note, années et 0 lus)
      # @return [Array<Scansion::Accents::Analyse>]
      def analyser_lignes(lines, mode: :auto, registre: :soutenu, transcriptions: {}, nombres: nil)
        if nombres
          return Scansion.avec_nombres(nombres) do
            analyser_lignes(lines, mode: mode, registre: registre, transcriptions: transcriptions)
          end
        end

        cache = Scansion.cache_pour(nil)
        # régime résolu UNE fois, puis transmis : syllabification et accents
        # travaillent ainsi sous le même régime
        mode = Scansion.detecter_mode(lines, cache: cache) if mode == :auto
        results = Scansion.traiter_lignes(lines, mode: mode, cache: cache, registre: registre, lier_les_vers: false)
        contemporain = (mode == :contemporain)
        # liaison d'un vers au suivant (règle 1.13), posée après le tirage 3.2
        liaisons = Scansion.liaisons_de_vers(lines, results, parle: contemporain && registre == :parle)
        tirage = contemporain && registre == :soutenu # 3.2 : registre soutenu seulement
        # cible du tirage 3.2 : mètre dominant du poème (vers contemporain) —
        # ex. un poème en octosyllabes tire les vers courts vers 8
        cible = nil
        counts = results.map(&:syllabes).select(&:positive?)
        if contemporain && counts.size >= 3
          top, n = counts.tally.max_by { |_, c| c }
          # seuls les mètres pairs classiques (6, 8, 10, 12) servent de cible :
          # un vers libre tiré vers un compte impair dominant serait suspect
          cible = top if n >= 2 && n * 2 >= counts.size && (6..12).cover?(top) && top.even?
        end
        results.zip(lines).each_with_index.map do |(res, text), i|
          marques = nil
          # règle 3.2 (Scansion::Rythme) : tirage accentuel, mode contemporain
          calcule = tirage ? Scansion::Rythme.attraction_accent(text, res, cache: cache, target: cible) : res
          calcule = Scansion.avec_liaison_initiale(calcule, liaisons[i])
          if transcriptions[i]
            impose = Scansion.resultat_impose(text, transcriptions[i])
            marques = Scansion.marques_lecture(transcriptions[i])
            # mêmes syllabes que la lecture calculée (seuls les accents ou les
            # groupes changent) : on garde son alignement exact des mots et
            # des lettres ; sinon, ses mots sont reportés sur les syllabes
            # imposées (Scansion.transposer_etendues), l'IPA en dernier recours
            res = impose.phones == calcule.phones ? calcule : Scansion.transposer_etendues(impose, calcule)
          else
            res = calcule
          end
          analyser_resultat(res, text, contemporain: contemporain, marques: marques)
        end
      end

      # Analyse accentuelle d'un seul vers, sans tirage vers le mètre : 3.1 et
      # 3.2 demandent le poème (analyser_lignes). :auto détecte le régime sur le
      # seul vers.
      # @param text [String] le vers
      # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
      # @return [Scansion::Accents::Analyse]
      def analyser_ligne(text, mode: :auto, registre: :soutenu, nombres: nil)
        return Scansion.avec_nombres(nombres) { analyser_ligne(text, mode: mode, registre: registre) } if nombres

        cache = Scansion.cache_pour(nil)
        mode = Scansion.detecter_mode([text], cache: cache) if mode == :auto
        res = Scansion.traiter_ligne(text, mode: mode, cache: cache, registre: registre)
        tirage = mode == :contemporain && registre == :soutenu # 3.2 : registre soutenu seulement
        res = Scansion::Rythme.attraction_accent(text, res, cache: cache) if tirage
        analyser_resultat(res, text, contemporain: mode == :contemporain)
      end

      # tête du mot : première partie non clitique (« c'est » -> « est »,
      # « l'ombre » -> « ombre ») ; un mot est fonctionnel si TOUTES ses
      # parties le sont (« n'est » -> n + est)
      def tete_de(tok)
        return nil unless tok.nature == :mot

        pcs = morceaux(tok).map(&:downcase)
        pcs.find { |p| !FRAGMENTS_CLITIQUES.include?(p) } || pcs.first
      end

      # (voir TERMINAISONS_VERBE_FINI pour l'heuristique de verbe fini)
      def tete_verbe_fini?(head)
        !head.nil? && head.match?(TERMINAISONS_VERBE_FINI)
      end

      # queue du mot : dernière partie non clitique (« qu'amer » -> amer,
      # « lorsqu'il » -> il, « jusqu'à » -> à) — c'est elle qui touche le mot
      # suivant
      def queue_de(tok)
        return nil unless tok.nature == :mot

        pcs = morceaux(tok).map(&:downcase)
        pcs.reverse.find { |p| !FRAGMENTS_CLITIQUES.include?(p) } || pcs.last
      end

      # Une frontière de groupe AVANT tokens[i] (mot) ? Modèle de Delattre :
      # un groupe rythmique est un groupe de sens — un mot plein avec ses
      # déterminants, clitiques, auxiliaire ou modal, adverbe et négation.
      # Les règles REGLES_FRONTIERE sont essayées dans l'ordre : chacune
      # renvoie une force (FORCE_*, frontière), false (pas de frontière,
      # décision finale) ou nil (ne s'applique pas). Aucune ne s'applique :
      # pas de frontière.
      # +syllabes+ (IPA du vers) sert aux règles qui lisent la prononciation
      # (frontiere_verbe : -ent muet).
      # @return [Integer, false] force de la frontière, ou false
      # @private
      def frontiere_avant?(tokens, i, contemporain: false, syllabes: nil)
        tok = tokens[i]
        return false unless tok.nature == :mot
        return false if i.zero?

        ctx = contexte_frontiere(tokens, i, contemporain, syllabes)
        REGLES_FRONTIERE.each do |regle|
          decision = send(regle, ctx)
          return decision unless decision.nil?
        end
        false
      end

      # @private
      def contexte_frontiere(tokens, i, contemporain, syllabes = nil)
        tok = tokens[i]
        pcs = morceaux(tok)
        nxt = tokens[i + 1]
        prev = tokens[i - 1]
        prev2 = i >= 2 ? tokens[i - 2] : nil # pas d'index négatif !
        ContexteFrontiere.new(
          tokens: tokens, i: i, tok: tok, morceaux: pcs,
          tete: tete_de(tok).to_s, # saute les fragments clitiques (c'est -> est)
          dernier: pcs.last.to_s.downcase,
          tete_suiv: nxt ? tete_de(nxt) : nil,
          prec: prev, tete_prec: prev ? queue_de(prev) : nil,
          tete_prec2: prev2 ? tete_de(prev2) : nil,
          contemporain: contemporain, syllabes: syllabes
        )
      end

      # @private
      def fonctionnel?(head) = MOTS_FONCTIONNELS.key?(head.to_s)

      # le mot précédent est PLEIN (jamais/rien/leur(s) comptent comme pleins
      # côté précédent)
      # @private
      def prec_plein?(ctx)
        ctx.prec.nature == :mot && ctx.tete_prec &&
          (!fonctionnel?(ctx.tete_prec) || CONTEMP_PRONOMS_PLEINS.include?(ctx.tete_prec))
      end

      # le mot précédent est-il un mot fonctionnel qui appelle la suite ?
      # @private
      def prec_fonctionnel?(ctx)
        ctx.prec.nature == :mot && !prec_plein?(ctx)
      end

      # locutions soudées (« à peu près », « quelque chose », « lors de »,
      # « tant que »), noms propres (« Peter Pan », « le dogue Liberté »)
      # @private
      def frontiere_locution(ctx)
        prev = ctx.tete_prec.to_s
        return false if LOCUTIONS_SANS_FRONTIERE.include?([prev, ctx.tete])
        return false if %w[de d du des].include?(ctx.tete) && PREP_COMPOSEES_DE.include?(prev)
        return false if %w[que qu].include?(ctx.tete) && LOCUTIONS_QUE.include?(prev)

        false if ctx.prec.nature == :mot && majuscule?(ctx.tok) && !premier_mot?(ctx)
      end

      # @private
      def majuscule?(tok) = tok.surface.match?(/\A\p{Lu}/)

      # @private
      def premier_mot?(ctx)
        ctx.tokens[0...ctx.i].none? { |t| t.nature == :mot && !t.surface.match?(/\A["“”]\z/) }
      end

      # adverbe de quantité + de (« tant de beauté ») : un déterminant. Pas de
      # frontière avant « de » ; avant l'adverbe, celle d'un déterminant :
      # coupe après un mot plein (« pourquoi | tant de », « boit | beaucoup
      # de »), collé à un mot fonctionnel (« un peu de », « il y a tant de »)
      # @private
      def frontiere_quantite(ctx)
        return false if de?(ctx.tok) && QUANTITES_DE.include?(ctx.tete_prec.to_s.downcase)
        return unless ctx.morceaux.size == 1 && QUANTITES_DE.include?(ctx.tete.downcase) &&
                      ctx.tokens[ctx.i + 1] && de?(ctx.tokens[ctx.i + 1])

        prec_fonctionnel?(ctx) ? false : FORCE_SYNTAGME
      end

      # le mot commence-t-il par la préposition de (« de », « d'eau ») ?
      # @private
      def de?(tok) = tok.nature == :mot && %w[de d].include?(morceaux(tok).first.to_s.downcase)

      # après une négation postverbale, le groupe verbal est fermé :
      # « n'est pas | oubliée », « ne suis pas | celui » ; pas après « pas
      # que » restrictif (« Ya pas qu'ça »), ni entre deux négations
      # @private
      def frontiere_apres_negation(ctx)
        return unless negation_postverbale?(ctx.tokens, ctx.i - 1)
        return false if (%w[que qu].include?(ctx.tete) && !que_conjonction?(ctx)) ||
                        NEGATIONS.include?(ctx.tete) || NEGATIONS_APRES_VERBE.include?(ctx.tete)

        CONJONCTIONS.key?(ctx.tete) ? FORCE_PROPOSITION : FORCE_SYNTAGME
      end

      # « que » suivi d'un pronom sujet est une conjonction (« n'oublie pas |
      # que je », « pas | qu'il ») ; sinon restrictif (« pas qu'ça »)
      # @private
      def que_conjonction?(ctx)
        suite = ctx.morceaux.drop(1).map(&:downcase)
        suite = [ctx.tete_suiv.to_s.downcase] if suite.empty?
        suite.first.to_s.match?(/\A(?:je|j|tu|il|elle|on|nous|vous|ils|elles)\z/)
      end

      # pas de frontière avant une négation postverbale (« ne meurt pas »,
      # « ne gicle plus », « n'y font guère »)
      # @private
      def frontiere_negation(ctx)
        false if negation_postverbale?(ctx.tokens, ctx.i)
      end

      # tokens[k] est-il une négation qui suit un verbe ? pas/guère/point/
      # rien : après n'importe quel mot ; plus/jamais/moins : après un
      # verbe fini ou dans une proposition niée (« ne … plus »)
      # @private
      def negation_postverbale?(tokens, idx)
        tok = tokens[idx]
        return false unless idx.positive? && tok&.nature == :mot && tokens[idx - 1].nature == :mot

        head = tete_de(tok).to_s.downcase
        avant = tokens[idx - 1]
        verbe = AUXILIAIRES.key?(morceaux(avant).last.to_s.downcase) || tete_verbe_fini?(tete_de(avant).to_s.downcase)
        return false if fonctionnel?(tete_de(avant).to_s.downcase) && !NEGATIONS.include?(head) && !verbe
        return true if NEGATIONS.include?(head)
        return false unless NEGATIONS_APRES_VERBE.include?(head)

        verbe || proposition_niee?(tokens, idx)
      end

      # un « ne/n' » plus tôt dans la même proposition (jusqu'à la
      # ponctuation précédente)
      # @private
      def proposition_niee?(tokens, idx)
        proposition = tokens[0...idx].reverse.take_while { |t| t.nature == :mot }
        proposition.any? { |t| morceaux(t).map(&:downcase).intersect?(%w[ne n]) }
      end

      # le sujet inversé ferme le groupe du verbe : « es-tu | encore là »,
      # « devient-on | éditeur », « existe-t-il | rien » ; la négation
      # (frontiere_negation, avant) reste avec lui (« viens-tu pas »)
      # @private
      def frontiere_inversion(ctx)
        FORCE_SYNTAGME if ctx.prec.nature == :mot && ctx.prec.surface.downcase.match?(INVERSION_SUJET)
      end

      # un pronom toujours sujet (SUJETS_CLITIQUES) ouvre sa proposition
      # après un mot plein : « les jours s'en vont | je demeure », « demain |
      # il part » ; pas après un mot fonctionnel (« et je », « qui je suis »)
      # @private
      def frontiere_sujet_clitique(ctx)
        return unless ctx.prec.nature == :mot && SUJETS_CLITIQUES.include?(ctx.morceaux.first.to_s.downcase)

        FORCE_PROPOSITION unless fonctionnel?(ctx.tete_prec.to_s.downcase)
      end

      # « quoi » après une préposition est tonique et ferme son groupe :
      # « de quoi | il retourne », « à quoi | tous les jours », « sans quoi |
      # rien » ; « à quoi bon » reste une locution
      # @private
      def frontiere_quoi(ctx)
        FORCE_SYNTAGME if quoi_complement?(ctx.prec, ctx.tete_prec2) && ctx.tete.downcase != 'bon'
      end

      # +tok+ est « quoi » et suit une préposition (tête +prec+)
      # @private
      def quoi_complement?(tok, prec)
        tok&.nature == :mot && queue_de(tok).to_s.downcase == 'quoi' && PREPOSITIONS.key?(prec.to_s.downcase)
      end

      # adverbe collé au mot suivant (« très beau », « trop tard ») ;
      # démonstratif qui appelle la suite (« ça résiste », « celui que »)
      # @private
      def frontiere_attachee(ctx)
        prev = ctx.tete_prec.to_s.downcase
        return unless ctx.prec.nature == :mot
        # « c'est pour ça | que » : un démonstratif complément laisse passer
        # la conjonction ; « celui que », « ce que » restent soudés
        return if DEMONSTRATIFS_NEUTRES.include?(prev) && CONJONCTIONS.key?(ctx.tete)
        # après une préposition, le démonstratif est complément et ferme son
        # groupe (« pour cela | renonce », « avec ça | il part »)
        return FORCE_SYNTAGME if DEMONSTRATIFS_NEUTRES.include?(prev) && PREPOSITIONS.key?(ctx.tete_prec2.to_s.downcase)

        false if ADVERBES_ATTACHES.include?(prev) || DEMONSTRATIFS.include?(prev) || prev == 'ce'
      end

      # modal + infinitif (« peuvent taper », « doit se tourner », « pu être »)
      # @private
      def frontiere_modal(ctx)
        return unless ctx.prec.nature == :mot && ctx.tete_prec.to_s.downcase.match?(MODAUX)

        head = ctx.morceaux.first.to_s.downcase
        false if CLITIQUES_OBJET.include?(head) || ctx.tete.downcase.match?(INFINITIF_APRES_MODAL)
      end

      # conjonction (que, et, comme…), « alors » en contemporain ; « si »
      # adverbe après une préposition (« de si loin ») ne coupe pas
      # @private
      def frontiere_conjonction(ctx)
        return false if ctx.tete == 'si' && PREPOSITIONS.key?(ctx.tete_prec.to_s)

        # « d'or » : complément en de, pas la conjonction « or »
        return if ctx.morceaux.size > 1 && ctx.morceaux.first.downcase == 'd'

        FORCE_PROPOSITION if CONJONCTIONS.key?(ctx.tete) || CONJONCTIONS.key?(ctx.dernier) ||
                             (ctx.contemporain && CONTEMP_CONJONCTIONS.key?(ctx.tete))
      end

      # auxiliaire (est, a, c'est…) : coupe après un mot plein (« Agonie
      # lente | est description »), collé à un pronom (« s'il est »)
      # @private
      def frontiere_auxiliaire(ctx)
        return unless AUXILIAIRES.key?(ctx.dernier)

        fonctionnel?(ctx.tete_prec) ? false : FORCE_PROPOSITION
      end

      # aucun, chacun… seuls ouvrent un groupe (« qu'amer | aucun s'efface »)
      # @private
      def frontiere_indefini(ctx)
        FORCE_SYNTAGME if ctx.morceaux.size == 1 && INDEFINIS_OUVRANTS.include?(ctx.tete) && prec_plein?(ctx)
      end

      # « en » : un mot plein suivi de « en » coupe (« je prie | en
      # silence ») ; sinon préposition devant un déterminant (« en ta
      # toison ») coupe, pronom (« en finir ») ne coupe pas
      # @private
      def frontiere_en(ctx)
        return unless ctx.tete == 'en'
        return FORCE_SYNTAGME if prec_plein?(ctx)

        ctx.tete_suiv && DETERMINANTS.key?(ctx.tete_suiv) ? FORCE_SYNTAGME : false
      end

      # préposition (y compris « de » complément, séparé ou soudé :
      # « combinaisons | de tubes », « peau | d'ange ») : coupe après un mot
      # plein, collée à un mot fonctionnel (« c'est pour », « vu de si loin »)
      # @private
      def frontiere_preposition(ctx)
        return unless PREPOSITIONS.key?(ctx.tete) || %w[de d].include?(ctx.morceaux.first.to_s.downcase)

        prec_fonctionnel?(ctx) ? false : FORCE_SYNTAGME
      end

      # déterminant : ouvre un syntagme après un mot plein (« nourrirai | ma
      # gorge », « l'ombre | les escrocs ») ; reste avec un mot fonctionnel
      # (« que le fond », « sans l'accuser »)
      # @private
      def frontiere_determinant(ctx)
        # vers classique : article ou pronom élidé (« lion | l'effroi ») — la
        # tête saute le l' ; en contemporain, frontiere_mots_pleins le couvre
        elide = !ctx.contemporain && ctx.morceaux.size > 1 && ctx.morceaux.first.downcase == 'l'
        return unless DETERMINANTS.key?(ctx.tete) || elide

        # « Après tout, | l'autre langage » : tout après une préposition est
        # un pronom, pas un déterminant
        if prec_fonctionnel?(ctx) &&
           !(ctx.tete_prec == 'tout' && ctx.tete_prec2 && PREPOSITIONS.key?(ctx.tete_prec2.to_s))
          return false
        end
        # « du/des » (génitif) collé à une PP infinitive (« à partir du col »)
        return false if %w[du des].include?(ctx.tete) && ctx.tete_prec2 && PREPOSITIONS.key?(ctx.tete_prec2.to_s) &&
                        ctx.tete_prec.to_s.match?(INFINITIF)

        FORCE_SYNTAGME
      end

      # vers classique : un verbe fini après un mot plein ouvre un groupe, la
      # frontière sujet | verbe (« les repus | commençaient », « les étoiles
      # du soir | brillent », « du large | emplira », « ennui | vient-il ») ;
      # ses clitiques passent avec lui (« des ondulations | leur donna »,
      # « les flots | se brisent »). Force de proposition : un verbe d'une
      # syllabe rejoint ses compléments, pas son sujet. Seulement sur indice
      # sûr (verbe_fini_sur?) ; en contemporain, frontiere_mots_pleins sépare
      # déjà deux mots pleins.
      # @private
      def frontiere_verbe(ctx)
        return if ctx.contemporain
        return false if clitique_preverbal?(ctx.prec) && verbe_apres_clitiques(ctx.tokens, ctx.i - 1, ctx.syllabes)
        return unless prec_plein?(ctx)

        verbe = clitique_preverbal?(ctx.tok) ? verbe_apres_clitiques(ctx.tokens, ctx.i, ctx.syllabes) : ctx.tok
        return unless verbe && !fonctionnel?(tete_de(verbe).to_s.downcase)

        FORCE_PROPOSITION if verbe_fini_sur?(verbe, ctx.syllabes)
      end

      # vers classique : un mot plein pris entre un groupe nominal et un
      # déterminant (ARTICLES_OBJET) est un verbe, qui ouvre un groupe avec
      # son complément ou son sujet inversé : « Vienne la nuit | sonne
      # l'heure », « Sous le pont Mirabeau | coule la Seine ». Sans
      # dictionnaire, frontiere_verbe manque les présents en -e ; ici
      # l'indice est la place, et une fin de verbe possible
      # (verbe_possible?). Le groupe nominal : des mots pleins précédés
      # d'un déterminant. Pas un nom propre (« le dogue Liberté »), ni un
      # mot à plusieurs morceaux.
      # @private
      def frontiere_verbe_transitif(ctx)
        return if ctx.contemporain || majuscule?(ctx.tok) || ctx.morceaux.size > 1
        return if fonctionnel?(ctx.tete.downcase) || !prec_plein?(ctx) || fonctionnel?(ctx.tete_prec.to_s.downcase)
        return unless verbe_possible?(ctx.tete.downcase)

        suivant = ctx.tokens[ctx.i + 1]
        return unless suivant&.nature == :mot && ARTICLES_OBJET.include?(morceaux(suivant).first.to_s.downcase)

        FORCE_PROPOSITION if groupe_nominal_avant?(ctx.tokens, ctx.i - 1)
      end

      # vers classique : un adjectif antéposé (ADJECTIFS_ANTEPOSES) après un
      # déterminant, une préposition ou « et » tient au mot qui le suit, son
      # nom : « une grande beauté », « mon bel ami », « d'un seul mot |
      # l'abîme » (pas un verbe), « du bel esprit | la carrière ». Pas en
      # contemporain : dans les lots corrigés, le lecteur coupe (« un petit |
      # plaisir », « ce beau | mensonge »).
      # @private
      def frontiere_nom_apres_adjectif(ctx)
        return if ctx.contemporain
        return unless ctx.prec.nature == :mot && ADJECTIFS_ANTEPOSES.include?(ctx.tete_prec.to_s)
        return if fonctionnel?(ctx.tete) || ctx.morceaux.size > 1 || prec_sur_cesure?(ctx)

        avant = ctx.i >= 2 ? ctx.tokens[ctx.i - 2] : nil
        false if avant.nil? || (avant.nature == :mot && AVANT_ADJECTIF.include?(queue_de(avant).to_s))
      end

      # le déterminant qui suit un verbe trouvé par frontiere_verbe_transitif
      # n'ouvre pas de groupe : le verbe prend son complément ou son sujet
      # inversé (« Le silence | étend son velours », « Sous le pont Mirabeau
      # | coule la Seine »), même quand le verbe a deux syllabes et ne
      # serait pas fusionné (fusionner_monosyllabes). Seulement si le verbe
      # a bien ouvert un groupe : après « font », « vont », « doit » la coupe
      # avant l’infinitif n’a pas lieu (frontiere_modal), et celle du
      # déterminant reste (« Les Amours font hâter | le pas »). Ni quand le
      # verbe finit sur la césure de l’alexandrin : le mètre y met l’accent,
      # la coupe reste (« Le couchant empourprait | mes vêtements de deuil »).
      # L’octosyllabe classique n’a pas de césure obligée (« Mon cœur |
      # suivit l’amour funeste »).
      # @private
      def frontiere_objet_du_verbe(ctx)
        return if ctx.i < 2 || ctx.prec.nature != :mot

        prec = contexte_frontiere(ctx.tokens, ctx.i - 1, ctx.contemporain, ctx.syllabes)
        return unless frontiere_verbe_transitif(prec) == FORCE_PROPOSITION
        return if prec_sur_cesure?(ctx)

        false if frontiere_avant?(ctx.tokens, ctx.i - 1, contemporain: ctx.contemporain, syllabes: ctx.syllabes)
      end

      # mot qui peut être un verbe conjugué, un infinitif ou un participe
      # présent, à sa fin (FIN_VERBALE, FIN_NON_VERBALE)
      # @private
      def verbe_possible?(mot)
        mot.match?(FIN_VERBALE) && !mot.match?(FIN_NON_VERBALE) && !ADVERBES_FIN_VERBALE.include?(mot)
      end

      # tokens[idx] termine-t-il des mots pleins précédés d'un déterminant ?
      # @private
      def groupe_nominal_avant?(tokens, idx)
        j = idx
        j -= 1 while j >= 0 && tokens[j].nature == :mot && !fonctionnel?(tete_de(tokens[j]).to_s.downcase)
        j >= 0 && tokens[j].nature == :mot && DETERMINANTS.key?(queue_de(tokens[j]).to_s.downcase)
      end

      # token entièrement fait de clitiques préverbaux (« se », « leur », « n'y »)
      # @private
      def clitique_preverbal?(tok)
        tok&.nature == :mot && morceaux(tok).all? { |p| CLITIQUES_PREVERBAUX.include?(p.downcase) }
      end

      # le verbe qui suit la suite de clitiques commençant en tokens[idx], s'il
      # est sûr ; nil sinon (« leur donna » -> donna ; « les flots » -> nil)
      # @private
      def verbe_apres_clitiques(tokens, idx, syllabes)
        j = idx
        j += 1 while clitique_preverbal?(tokens[j])
        verbe = tokens[j]
        verbe if verbe&.nature == :mot && j > idx && verbe_fini_sur?(verbe, syllabes)
      end

      # verbe fini reconnu sans dictionnaire (voir INVERSION_SUJET) : sujet
      # inversé, futur, passé simple en -a, imparfait en -ait, ou -ent muet
      # (« brillent » bʁi-jə, « vient » vjɛ̃ ; pas « vent » vɑ̃)
      # @private
      def verbe_fini_sur?(tok, syllabes)
        return true if tok.surface.downcase.match?(INVERSION_SUJET)

        tete = tete_de(tok).to_s.downcase
        return true if tete.match?(FUTUR) || (tete.size >= 4 && tete.match?(PASSE_SIMPLE_A)) ||
                       (tete.match?(IMPARFAIT_AIT) && !tete.match?(NOMS_EN_AIT))

        ent_muet?(tok, tete, syllabes)
      end

      # @private
      def ent_muet?(tok, tete, syllabes)
        return false unless syllabes && tok.debut && tok.fin && tete.match?(/[^m]ent\z/)

        !syllabes[tok.debut..tok.fin].join.match?(/ɑ̃\z/)
      end

      # vers classique : un participe en -é/-i/-u après un nom ouvre un groupe
      # quand il ouvre son propre complément (« la date | choisie au fond de
      # ta pensée », « un prêtre | ami des lois ») ; sans complément, il
      # ferme le groupe de son nom comme un adjectif (« le sol sacré », « un
      # vent glacé | pleurait », « sera l'ombre infinie »). En -it, -ît, le
      # mot est le plus souvent un verbe fini (« le jour | fuit », « fit »,
      # « doit ») : la frontière reste (participe_sans_complement_coupe?).
      # Sauf nom propre capitalisé (« le dogue Liberté ») et terminaison de
      # nom ou d'adjectif (NON_PARTICIPES : « grand oiseau », « sombre
      # ennui ») ; en contemporain, frontiere_mots_pleins le couvre
      # @private
      def frontiere_participe(ctx)
        return if ctx.contemporain

        return unless prec_plein?(ctx) && !tete_verbe_fini?(ctx.tete_prec)
        return if majuscule?(ctx.tok) || !participe?(ctx.tete)

        FORCE_MOTS_PLEINS if participe_sans_complement_coupe?(ctx) || complement_suit?(ctx) || prec_sur_cesure?(ctx)
      end

      # mots qui coupent même sans complément : mot fonctionnel, verbe en
      # -it (VERBE_EN_IT), verbe précédé d'un pronom élidé (« Colette |
      # t'oublie »), adverbe qui ouvre une comparaison (« tendus | aussi bien
      # que » ; mais « se quitter ainsi », « L'enthousiasme aussi | vient »)
      # @private
      def participe_sans_complement_coupe?(ctx)
        fonctionnel?(ctx.tete) || ctx.tete.match?(VERBE_EN_IT) || comparaison_suit?(ctx) ||
          (ctx.morceaux.size > 1 && PRONOMS_ELIDES.include?(ctx.morceaux.first.downcase))
      end

      # « aussi », « ainsi » suivis de « que », de « bien », ou d'un mot puis
      # « que » (« aussi chère | que moi »)
      # @private
      def comparaison_suit?(ctx)
        return false unless ADVERBES_COMPARATIFS.include?(ctx.tete)

        suivants = ctx.tokens[(ctx.i + 1)..(ctx.i + 2)].to_a.map do |t|
          t.nature == :mot ? morceaux(t).first.downcase : nil
        end
        %w[que qu bien].include?(suivants[0]) || %w[que qu].include?(suivants[1])
      end

      # le mot précédent finit sur la césure de l'alexandrin (syllabe 6) : le
      # mètre l'accentue, la coupe reste (« Le couchant empourprait | mes
      # vêtements », « le vent | affolé », « un chef | hardi »). Pas
      # l'octosyllabe, sans césure obligée.
      # @private
      def prec_sur_cesure?(ctx)
        ctx.syllabes&.size == 12 && !ctx.prec.fin.nil? && ctx.prec.fin == CESURES[12]
      end

      # le mot suivant ouvre un complément (préposition, du, des, en)
      # @private
      def complement_suit?(ctx)
        suivant = ctx.tokens[ctx.i + 1]
        suivant&.nature == :mot && OUVRE_COMPLEMENT.include?(morceaux(suivant).first.to_s.downcase)
      end

      # les mots fonctionnels (« qui », « nous ») gardent la frontière : le
      # filtre NON_PARTICIPES ne vise que les noms et adjectifs
      # @private
      def participe?(tete)
        return false unless tete.match?(PARTICIPES)

        fonctionnel?(tete) || !tete.match?(NON_PARTICIPES) || tete.match?(PARTICIPE_EU)
      end

      # vers classique, deux mots pleins restent ensemble (« la belle table
      # ronde ») : ce sont les syntagmes et les propositions qui coupent.
      # Vers contemporain, deux mots pleins se séparent (« reflets |
      # dérisoires ») ; « qui », « dont », « où » coupent dans les deux
      # régimes (« rien | qui jaillisse ») — frontière faible : un mot d'une
      # syllabe la fait céder (fusionner_monosyllabes : « un premier fond »,
      # « deviens vieux »)
      # @private
      def frontiere_mots_pleins(ctx)
        return unless prec_plein?(ctx)
        return FORCE_PROPOSITION if %w[qui dont où].include?(ctx.tete)
        # vers classique : un mot plein ne coupe pas du suivant (« la belle
        # table ronde ») ; seuls les syntagmes et propositions le font
        return unless ctx.contemporain
        return false if INDEFINIS.key?(ctx.tete) # « crois même », « fois même »

        FORCE_MOTS_PLEINS
      end
      private(*REGLES_FRONTIERE, :de?, :contexte_frontiere, :prec_plein?, :prec_fonctionnel?, :fonctionnel?,
              :majuscule?, :premier_mot?, :negation_postverbale?, :proposition_niee?, :que_conjonction?,
              :verbe_fini_sur?, :ent_muet?, :clitique_preverbal?, :verbe_apres_clitiques, :participe?,
              :quoi_complement?, :verbe_possible?, :groupe_nominal_avant?, :complement_suit?,
              :participe_sans_complement_coupe?, :comparaison_suit?, :prec_sur_cesure?)

      # Analyse accentuelle d'un Resultat DÉJÀ calculé (ex. par traiter_ligne) :
      # utile aux outils en aval (gem claudel) qui réutilisent une scansion
      # existante. Public.
      #
      # Avec le cache partagé (Scansion.cache_lignes), l'analyse d'un Resultat
      # qui en sort est gardée à côté de lui, gelée comme lui (qui veut la
      # modifier la copie) : un poème renvoyé après une frappe ne réanalyse
      # que le vers modifié, et les variantes d'un vers contemporain (1.2 b,
      # 3.2) ne sont notées qu'une fois. Pas les lectures imposées, ni un
      # Resultat construit hors du cache (non gelé : un autre objet à chaque
      # demande, que rien ne retrouverait).
      # @param res [Scansion::Resultat] résultat de traiter_ligne/scander_ligne
      # @param text [String] le vers d'origine
      # @param contemporain [Boolean] applique les règles de groupement du
      #   vers contemporain (voir frontiere_avant?)
      # @param marques [Hash, nil] marques d'une lecture imposée
      #   (Scansion.marques_lecture) : groupes et accents voulus à la main
      # @return [Scansion::Accents::Analyse]
      def analyser_resultat(res, text, contemporain: false, marques: nil)
        cache = Scansion.cache_lignes
        return calculer_analyse(res, text, contemporain, marques) unless cache && marques.nil? && res.frozen?

        # l'identité du Resultat fait la clé ; l'entrée le garde et le
        # revérifie (un identifiant ne dit rien d'un objet disparu)
        cle = [:analyse, res.object_id, -text, contemporain, Nombres.lecture, Scansion.diction?].freeze
        garde = cache[cle]
        return garde[1] if garde && garde[0].equal?(res)

        analyse = calculer_analyse(res, text, contemporain, nil)
        # avant le gel : calculés une fois, gardés avec l'analyse
        analyse.sons
        analyse.mesures
        cache[cle] = [res, analyse]
        analyse
      end

      private

      def calculer_analyse(res, text, contemporain, marques)
        warns = []
        warns << "scansion n'a pas pu aligner (res.aligne faux)" if res.respond_to?(:aligne) && !res.aligne

        # nettoyage : un backend peut émettre des apostrophes ou autres signes
        # de ponctuation dans l'IPA — on ne garde que lettres/marques IPA
        syls = res.phones.split('-').map { |s| s.strip.gsub(/[[:punct:]]/u, '') }.reject(&:empty?)
        # garde-fou : un segment phonétique par syllabe comptée
        # (ex. CLI : "o-kwɛ̃-dy-fø-dɑ̃-la-lɑ̃-gœʁ-de-ʁɛ-və-ʁi" = 12/12).
        if res.respond_to?(:syllabes) && res.syllabes != syls.size
          warns << "compte de syllabes (#{res.syllabes}) ≠ segments phonétiques (#{syls.size}) : " \
                   "l'alignement peut dériver"
        end

        # tokens du texte tel que normalisé par Scansion.normaliser_entree (masqué
        # par autant d'espaces, voir tokeniser) : les morceaux de ses mots
        # correspondent alors un à un à Scansion.mots_de / Resultat#etendues_mots
        tokens = tokeniser(text)
        aligner_mots(res, tokens, syls, warns)
        groups = construire_groupes(tokens, contemporain: contemporain, syllabes: syls)
        groups = fusionner_monosyllabes(groups)
        groups = fusionner_groupes_fonctionnels(groups)
        # lecture marquée : ses « | » décrivent TOUS les groupes (sans « | »,
        # un seul groupe : effacer une coupe fusionne les deux groupes)
        groups = regrouper(tokens, marques[:coupes], syls) if marques
        groups.each { |g| g.accent = placer_accent(g, syls, tokens) }
        enjamber_groupe_final(groups, marques) if marques && Scansion.diction?
        # accents de diction (diction.rb) : l'accent de groupe reste celui
        # que donne le groupe, les autres marques sont de diction
        diction = Scansion.diction?
        imposer_accents(groups, marques[:accents]) if marques && !diction
        wacc = accents_mots(tokens, syls, indice_cesure(syls.size, contemporain: contemporain))
        temps = temps(tokens, syls, groups, wacc)
        temps = (temps | marques[:accents].select { |i| i < syls.size }).sort if marques && !diction
        diction &&= diction_de(tokens, syls, groups, marques)

        analysis = Analyse.new(texte: text, syllabes: syls, tokens: tokens,
                               groupes: groups, accents_mots: wacc, avertissements: warns,
                               graphies: graphies_de(res, text, syls),
                               temps: temps, diction: diction || nil,
                               regime: contemporain ? :contemporain : :classique)
        analysis.avertissements.concat(valider(analysis))
        analysis
      end

      # Groupes d'une lecture imposée, coupés après les syllabes +coupes+ : un
      # groupe se ferme à la fin du mot qui contient la coupe ; la ponctuation
      # qui suit le mot reste avec lui. Exception : une coupe suivie, dans son
      # mot, de syllabes en e seulement (« ˈlɛ |-sə ») reste où elle est, ces
      # syllabes passant au groupe suivant (Groupe#coupe, #report) — le e
      # final se lit avec ce qui suit. Les frontières voulues à la main sont dures.
      # @param tokens [Array<Token>]
      # @param coupes [Array<Integer>] indices de syllabes
      # @param syls [Array<String>] syllabes du vers
      # @return [Array<Groupe>]
      def regrouper(tokens, coupes, syls)
        groups = []
        current = []
        restantes = coupes.sort
        fermeture = nil # [coupe dans le mot ou nil, fin du mot] quand le groupe doit se fermer
        report = nil
        tokens.each do |t|
          if fermeture && t.nature == :mot && current.any?
            coupe, fin_mot = fermeture
            groups << Groupe.new(current, nil, true, FORCE_PONCTUATION, coupe, report)
            report = coupe && ((coupe + 1)..fin_mot)
            current = []
            fermeture = nil
          end
          current << t
          next unless t.nature == :mot && t.fin

          coupees = restantes.take_while { |c| c <= t.fin }
          next if coupees.empty?

          restantes -= coupees
          c = coupees.max
          fermeture = [c < t.fin && c >= t.debut.to_i && queue_en_e?(syls, c + 1, t.fin) ? c : nil, t.fin]
        end
        groups << Groupe.new(current, nil, nil, nil, nil, report) unless current.empty?
        groups
      end

      # Les syllabes +premiere+..+derniere+ n'ont pour voyelle que le schwa
      # (« sə », « tʁə »).
      def queue_en_e?(syls, premiere, derniere)
        (premiere..derniere).all? do |i|
          syl = syls[i].to_s
          syl.include?(SCHWA) && !syl.delete(SCHWA).match?(Scansion::PHONEME_VOYELLE)
        end
      end

      # Groupe enjambant (lecture marquée, accents de diction) : un dernier
      # groupe de mots fonctionnels seuls dont l'accent est marqué ˌ
      # (« pʁe-pa-ˈʁɛ |-ˌle », suivi au vers d'après de « biberons ») n'a
      # pas d'accent de groupe dans ce vers ; son ˌ reste un accent de diction.
      def enjamber_groupe_final(groups, marques)
        g = groups.last
        return unless g&.accent && marques[:diction].to_a.include?(g.accent) && tout_fonctionnel?(g)

        g.accent = nil
      end

      # Accent de chaque groupe : la dernière syllabe marquée ˈ qu'il couvre,
      # s'il y en a une (sinon l'accent calculé reste).
      def imposer_accents(groups, accents)
        groups.each do |g|
          lo = g.debut
          hi = g.fin
          next if lo.nil? || hi.nil?

          marque = accents.select { |i| i.between?(lo, hi) }.max
          g.accent = marque if marque
        end
      end

      # Resultat#graphies, si elles portent bien sur +text+ et retombent sur les
      # mêmes syllabes que +syls+ (sinon nil).
      def graphies_de(res, text, syls)
        return nil unless res.respond_to?(:graphies) && res.graphies && res.texte == text

        graphies = res.graphies.reject(&:empty?)
        graphies.map { |g| g.map(&:phones).join } == syls ? graphies : nil
      end

      # ---- tokens ------------------------------------------------------------

      # Tokens de +text+ avec leurs positions en caractères dans +text+. Ce
      # que normaliser_entree remplace par une espace est masqué par autant
      # d'espaces : mêmes tokens que tokeniser(normaliser_entree(text)), mais
      # les positions restent celles du texte d'origine.
      def tokeniser(text)
        masque = Scansion.masque(text)
        tokens = []
        masque.scan(REGEXP_MOTS) do |m|
          md = Regexp.last_match
          kind = m.match?(REGEXP_PONCTUATION) ? :ponct : :mot
          tokens << Token.new(surface: m.delete(Scansion::JOINT_INVISIBLE), nature: kind,
                              char_debut: md.begin(0), char_fin: md.end(0) - 1)
        end
        # nombres lus en lettres (Scansion::Nombres) : un token par mot écrit
        # (« trente et un » : 3), aux positions des chiffres
        Nombres.occurrences(text).each do |debut, fin, lettres|
          lettres.split.each { |m| tokens << Token.new(surface: m, nature: :mot, char_debut: debut, char_fin: fin) }
        end
        tokens.each_with_index.sort_by { |t, i| [t.char_debut, i] }.map(&:first)
      end

      # morceaux d'un token mot, découpés exactement comme Scansion.mots_de
      # (apostrophes et traits d'union séparent : "l'accuser" -> ["l", "accuser"])
      def morceaux(tok)
        tok.surface.split(/['’-]/).reject(&:empty?)
      end

      # ---- alignement tokens <-> syllabes ---------------------------------------
      #
      # Voie normale : Resultat#etendues_mots, calculé par scansion lui-même en
      # alignant lettres et phones — exact par construction, sans appel espeak
      # supplémentaire.
      #
      # Repli (résultats sans étendues, ex. sortie brute d'espeak) : on phonétise
      # chaque mot distinct isolément, puis on apparie goulûment son IPA (sans
      # schwa) aux syllabes consécutives du vers. Retirer ə absorbe la
      # principale source d'écart entre phonétisation isolée et en contexte :
      # l'e caduc restauré par scansion en contexte mais absent du mot isolé
      # (et parfois l'inverse). Les mots qu'on ne peut apparier reçoivent une
      # part proportionnelle des syllabes restantes et sont signalés.
      #
      # NB : phonemizer_ffi n'est pas sûr entre threads (état global de
      # libespeak-ng) — protéger par un Mutex les appels sur tout un corpus si
      # l'on parallélise ailleurs.

      def aligner_mots(res, tokens, syls, warns)
        return if syls.empty?

        words = tokens.select { |t| t.nature == :mot }
        return if words.empty?

        spans = res.respond_to?(:etendues_mots) ? res.etendues_mots : nil
        if spans && spans.size == words.sum { |t| morceaux(t).size }
          si = 0
          words.each do |tok|
            first = nil
            last = nil
            morceaux(tok).each do
              sp = spans[si]
              si += 1
              next unless sp && sp[:fin] >= sp[:debut]

              first = sp[:debut] if first.nil? || sp[:debut] < first
              last = sp[:fin] if last.nil? || sp[:fin] > last
            end
            tok.debut = first
            tok.fin = last
          end
          return
        end

        aligner_mots_ipa(words, syls, warns)
      end

      def aligner_mots_ipa(words, syls, warns)
        uniq = words.map { |t| t.surface.downcase }.uniq
        ipa_list = Phonemizer.phonemize(uniq, language: 'fr-fr')
        ipa_list = [ipa_list] if ipa_list.is_a?(String) # entrée d'un seul mot
        ipa = uniq.zip(ipa_list).to_h
        cibles = words.map { |t| normaliser(ipa[t.surface.downcase]) }
        normes = syls.map { |s| normaliser(s) } # une fois : la reprise les relit sans cesse

        pos = 0
        unmatched = []
        words.each_with_index do |tok, wi|
          target = cibles[wi]
          start  = pos
          rest_words = words.size - wi # ce mot + les suivants
          acc = ''

          if target.empty? # mot phonétisé en rien (ex. e muet isolé)
            pos += 1 unless syls.size - pos - 1 < rest_words - 1
          else
            while pos < syls.size && (syls.size - pos - 1) >= rest_words - 1
              candidate = acc + normes[pos]
              break unless target.start_with?(candidate)

              acc = candidate
              pos += 1
              break if acc == target
            end
          end

          if pos == start || (!target.empty? && acc != target)
            # pas d'appariement complet : jusqu'au mot suivant qu'on retrouve
            # (reprise), sinon part proportionnelle des syllabes restantes
            reprise = reprise_apres(cibles, normes, wi, start)
            pos = if reprise
                    j, k = reprise
                    start + [(k - start).fdiv(j - wi).ceil, k - start - (j - wi - 1)].min
                  else
                    pos + [[(syls.size - pos).fdiv(rest_words).ceil, 1].max, syls.size - pos].min
                  end
            unmatched << tok.surface
          end
          tok.debut = start
          tok.fin   = pos - 1
        end

        warns << "mots non alignés (répartition proportionnelle) : #{unmatched.uniq.join(', ')}" if unmatched.any?
      end

      # Reprise après un mot non apparié (indice +wi+, ses syllabes commençant
      # à +start+) : [j, k], le mot suivant j qu'on retrouve entier à partir
      # de la syllabe k, les mots wi..j-1 se partageant les syllabes
      # start..k-1 (une au moins chacun). Parmi les reprises possibles, celle
      # d'où s'enchaînent le plus de mots appariés, puis la plus proche :
      # « Mohammed, va donc tuer » lu « u-mo-a-mɛd-va-… » (Mohammed lu à
      # l'anglaise par espeak) donne à Mohammed mo-a-mɛd, quand la part
      # proportionnelle lui donnait deux syllabes et coupait le groupe après
      # « va ». nil si aucun mot suivant ne se retrouve.
      def reprise_apres(cibles, syls, mot_perdu, start)
        meilleure = nil
        ((mot_perdu + 1)...cibles.size).each do |j|
          next if cibles[j].empty?

          ((start + j - mot_perdu)...syls.size).each do |k|
            n = enchainement(cibles, syls, j, k)
            meilleure = [n, j, k] if n.positive? && (meilleure.nil? || n > meilleure[0])
          end
        end
        meilleure&.drop(1)
      end

      # Nombre de mots appariés d'affilée, du mot +mot+ à partir de la
      # syllabe +syl+.
      def enchainement(cibles, syls, mot, syl)
        n = 0
        while mot < cibles.size && !cibles[mot].empty?
          fin = appariement(cibles[mot], syls, syl, cibles.size - mot)
          break unless fin

          n += 1
          mot += 1
          syl = fin
        end
        n
      end

      # Fin (exclue) des syllabes (déjà normalisées) qui, depuis +syl+,
      # épellent exactement +target+, en laissant une syllabe à chacun des +rest_words+ - 1 mots
      # suivants ; nil sinon.
      def appariement(target, syls, syl, rest_words)
        acc = ''
        while syl < syls.size && (syls.size - syl - 1) >= rest_words - 1
          acc += syls[syl]
          return nil unless target.start_with?(acc)

          syl += 1
          return syl if acc == target
        end
        nil
      end

      # IPA comparable entre la phonétisation d'un mot (espeak brut) et les
      # syllabes : même nettoyage que l'IPA du vers (Scansion.nettoyer_ipa :
      # « ɡ » U+0261 -> « g », API anglaise d'espeak, marques), sans schwa
      # ni tiret. Sans lui, tout mot contenant un g restait non aligné.
      def normaliser(str)
        Scansion.nettoyer_ipa(str).tr(SCHWA, '').tr('-', '')
      end

      # ---- groupes ------------------------------------------------------------

      # indice 0-based de la syllabe de césure (voir CESURES), nil sinon. En
      # vers contemporain, une césure de CESURES_TOUS_REGIMES ne vaut que là
      # où un groupe finit déjà : pas d'ictus de césure dans un mot qui la
      # chevauche (+contemporain+ : nil pour elle).
      def indice_cesure(n, contemporain: false)
        return if contemporain && CESURES_TOUS_REGIMES.key?(n)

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
      # @private
      def accents_mots(tokens, syls, caesura = nil)
        acc = []
        tokens.each do |t|
          next unless t.nature == :mot && t.debut && t.fin && t.fin >= t.debut
          next if morceaux(t).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) } # mot fonctionnel
          # les verbes finis ne portent pas d’accent secondaire propre (ˌ) :
          # « font », « fondra » restent sans ˌ au milieu du groupe verbal
          next if tete_verbe_fini?(tete_de(t))

          i = t.fin
          i -= 1 while i > t.debut && !porte_accent?(syls[i])
          # ictus de césure : un mot coupé par la césure (4//4, 6//6, 7//7) porte son
          # accent secondaire SUR la syllabe de césure, plus fort que sa finale
          # (« res|piration » -> ˌʁɛs et non ˌsjɔ̃)
          if caesura && t.debut <= caesura && caesura <= t.fin &&
             porte_accent?(syls[caesura]) && caesura < i
            i = caesura
          end
          acc << i if porte_accent?(syls[i])
        end
        acc.uniq
      end
      # public, bien que défini parmi les méthodes privées : appelé d'ailleurs
      # (interne, voir spec/surface_spec.rb)
      public :accents_mots

      # Un groupe rythmique (groupe de sens) se termine à chaque frontière
      # (frontiere_avant?) et après chaque signe de ponctuation ; chaque
      # groupe garde la force de la frontière qui le ferme (Groupe#force,
      # utilisée par fusionner_monosyllabes). L'accent ira sur la dernière
      # syllabe portant un noyau du groupe.
      def construire_groupes(tokens, contemporain: false, syllabes: nil)
        groups = []
        current = []
        tokens.each_with_index do |tok, i|
          if tok.nature == :ponct
            unless current.empty?
              groups << Groupe.new(current, nil, contemporain ? true : nil, FORCE_PONCTUATION)
              current = []
            end
          else
            force = current.empty? ? false : frontiere_avant?(tokens, i, contemporain: contemporain, syllabes: syllabes)
            if force
              groups << Groupe.new(current, nil, nil, force)
              current = []
            end
            current << tok
          end
        end
        groups << Groupe.new(current, nil) unless current.empty?
        groups
      end

      # Un groupe d'une seule syllabe rejoint un voisin (Delattre : un groupe
      # de sens compte rarement une syllabe) : « un premier | fond » -> un
      # groupe, « tu deviens | vieux » -> un groupe, « goût | du sang » -> un
      # groupe. Il franchit la plus faible de ses deux frontières (jamais une
      # ponctuation) ; à force égale, il rejoint le plus court, puis le suivant.
      # Un mot qui ouvre la suite (« et », « que », « dans ») la rejoint toujours
      # (fusion_cote).
      def fusionner_monosyllabes(groups)
        out = groups.dup
        loop do
          k = out.each_index.find { |j| out.size > 1 && syllabes_de(out[j]) == 1 && fusion_cote(out, j) }
          break if k.nil?

          if fusion_cote(out, k) == :gauche
            out[k - 1] = Groupe.new(out[k - 1].tokens + out[k].tokens, nil, out[k].dure, out[k].force)
            out.delete_at(k)
          else
            out[k] = Groupe.new(out[k].tokens + out[k + 1].tokens, nil, out[k + 1].dure, out[k + 1].force)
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
        # un mot qui ouvre ce qui suit (« et », « que », « dans », « se »)
        # rejoint la suite : « vient d'entrer | et que le plaisir sort »
        return :droite if ouvrant?(groups[idx])

        return gauche < droite ? :gauche : :droite unless gauche == droite

        # à force égale, vers le voisin le plus court (« truffé d'or | en ta
        # chair »), puis vers le suivant
        syllabes_de(groups[idx - 1]) < syllabes_de(groups[idx + 1]) ? :gauche : :droite
      end

      # groupe fait de mots qui appellent la suite : conjonction (hors
      # « donc », « or », souvent adverbe ou nom), préposition, clitique
      # préverbal, article ou possessif. Pas les pronoms, adverbes ni nombres,
      # qui finissent souvent leur groupe (« sachant plus | que », « qui
      # prête tout | et », « Louis quinze | et »).
      def ouvrant?(group)
        mots = group.tokens.select { |t| t.nature == :mot }
        !mots.empty? && mots.all? do |t|
          morceaux(t).all? { |p| MOTS_OUVRANTS.key?(p.downcase) }
        end
      end

      def syllabes_de(group)
        lo = group.tokens.filter_map(&:debut).min
        hi = group.tokens.filter_map(&:fin).max
        lo && hi ? hi - lo + 1 : 0
      end

      # Un groupe composé UNIQUEMENT de mots fonctionnels (et, qui, sans, le…)
      # ne porte pas d'accent : on le fusionne dans le groupe suivant.
      def fusionner_groupes_fonctionnels(groups)
        out = groups.dup
        i = 0
        while i < out.size - 1
          # un groupe fermé par une ponctuation (dure) n'est jamais recollé
          # au suivant : « Après tout, | l'autre », « donc, | me vautrant »,
          # « elle, | image obscure »
          if tout_fonctionnel?(out[i]) && !out[i].dure
            out[i + 1] = Groupe.new(out[i].tokens + out[i + 1].tokens, nil, out[i + 1].dure, out[i + 1].force)
            out.delete_at(i)
          else
            i += 1
          end
        end
        out
      end

      def tout_fonctionnel?(group)
        # un verbe être/avoir ou une négation porte l'accent du groupe verbal
        # (« je ne suis pas | celui », « qui n'est pas | oubliée »)
        return false if group.tokens.any? do |t|
          t.nature == :mot && (AUXILIAIRES.key?(morceaux(t).last.to_s.downcase) ||
                              NEGATIONS.include?(tete_de(t).to_s.downcase))
        end

        # le sujet inversé et le démonstratif complément portent l'accent de
        # leur groupe (« es-tu | encore », « pour cela | renonce »)
        mots = group.tokens.select { |t| t.nature == :mot }
        return false if mots.any? { |t| t.surface.downcase.match?(INVERSION_SUJET) }
        return false if mots.size > 1 && DEMONSTRATIFS_NEUTRES.include?(queue_de(mots.last).to_s.downcase)
        return false if mots.size > 1 && quoi_complement?(mots.last, queue_de(mots[-2]))

        group.tokens.each_with_index.all? do |t, k|
          # « d'or » (de + nom) n'est PAS fonctionnel : « or » est ici le nom,
          # pas la conjonction — sinon le groupe « d'or » collerait au suivant ;
          # de même après un déterminant (« l'or », « cet or », « son or »)
          next false if t.nature == :mot && t.surface.match?(/\Ad['’]/i)
          next false if or_nom?(t, k.positive? ? group.tokens[k - 1] : nil)

          t.nature == :ponct || morceaux(t).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) }
        end
      end

      # « or » nom : élidé après l' (« l'or ») ou précédé d'un déterminant
      def or_nom?(tok, prec)
        return false unless tok.nature == :mot && tete_de(tok).to_s.downcase == 'or'

        morceaux(tok).size > 1 || (prec&.nature == :mot && DETERMINANTS.key?(queue_de(prec).to_s.downcase))
      end

      # ---- place de l'accent ---------------------------------------------------

      # Règle 2 : on remonte de la dernière syllabe du groupe jusqu'à la première
      # syllabe accentuable.
      def placer_accent(group, syls, tokens = nil)
        return nil if group.tokens.empty?

        lo = group.debut
        hi = group.fin
        return nil if lo.nil? || hi.nil?

        lo = [lo, 0].max
        hi = [hi, syls.size - 1].min
        return nil if lo > hi

        return hi if tokens && e_fixe_final?(group, hi, syls, tokens)

        i = hi
        i -= 1 while i > lo && !porte_accent?(syls[i])
        i
      end

      # Un monosyllabe à e fixe (que, le, ce, de…) qui finit le vers, ou son
      # groupe devant une ponctuation (pas des guillemets : « que le "moi" »),
      # en gardant son e porte l'accent sur ce e : « de ce que » -> də-sə-ˈkə,
      # « ni de » -> ni-ˈdə, « dis-le, » -> di-ˈlə. Postposé par un trait
      # d'union, seul « le » le garde (« Saurais-je sans » -> so-ˈʁɛ-ʒə).
      def e_fixe_final?(group, fin, syls, tokens)
        tok = group.tokens.reverse_each.find { |t| t.nature == :mot }
        return false unless tok&.fin == fin && noyau(syls[fin]) == SCHWA

        parts = morceaux(tok).map { |p| p.to_s.downcase }
        return false unless Scansion::SCHWA_STABLE.include?(parts.last) && (parts.size == 1 || parts.last == 'le')

        suite = tokens[(tokens.index(tok) + 1)..].first
        suite.nil? || (suite.nature == :ponct && !suite.surface.match?(/\A["«»“”„‘’'(\[]+\z/))
      end

      # noyau effectif d'une syllabe : ses caractères voyelles, mais un y/ɥ
      # initial suivi d'une autre voyelle est un glide, pas un noyau
      # ("yi" -> i ; "ty" (tu) -> y reste un noyau)
      def noyau(syl)
        return '' if syl.nil?

        chars = syl.chars.select { |c| VOYELLES.include?(c) }
        chars.shift if chars.size > 1 && GLIDES.include?(chars.first.to_s)
        chars.join
      end

      # une syllabe porte l'accent si son noyau est une vraie voyelle
      # (ni schwa, ni glide seul)
      def porte_accent?(syl)
        n = noyau(syl)
        !n.empty? && n != SCHWA
      end

      # ---- validation ----------------------------------------------------------
      #
      # L'alexandrin, l'octosyllabe et le vers de 14 fournissent une référence gratuite : la
      # dernière syllabe (la rime) doit porter l'accent du dernier groupe.
      # L'absence de frontière à la césure n'est pas une anomalie : un groupe
      # peut la traverser.

      def valider(a)
        w = []
        n = a.syllabes.size
        return w unless indice_cesure(n)

        last = a.groupes.last
        if last.nil? || last.accent != n - 1
          w << "vers de #{n} : la rime (syllabe #{n}) n'est pas l'accent du dernier groupe"
        elsif !porte_accent?(a.syllabes[n - 1])
          w << "vers de #{n} : la syllabe de rime n'a pas de noyau accentuable — élision suspecte en fin de vers"
        end
        w
      end
    end

    # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
    private_class_method :tete_de, :tete_verbe_fini?, :queue_de
  end
end

# ---- démo -------------------------------------------------------------------

if __FILE__ == $PROGRAM_NAME
  corpus = [
    'Au coin du feu, dans la langueur des rêveries!',
    "Le jour n'est pas plus pur que le fond de ma nuit",
    'Dites, sans l’accuser de chercher un esclave,'
  ]
  Scansion::Accents.analyser_lignes(corpus).each do |a|
    puts a.texte
    puts "  #{a.notation}   (#{a.syllabes.size} syll.)"
    puts "  accents (phrase): #{a.accents.map { |i| i + 1 }.join(', ')}"
    puts "  accents (mot):    #{a.accents_mots.map { |i| i + 1 }.join(', ')}"
    a.avertissements.each { |w| puts "  ⚠ #{w}" }
    puts
  end
end

# Dépendance mutuelle (appels à l'exécution seulement) : chargée après la
# définition du module, et seulement si l'autre fichier ne l'a pas déjà fait,
# pour éviter l'avertissement « circular require ».
require_relative 'rythme' unless defined?(Scansion::Rythme)
require_relative 'temps'
require_relative 'diction'
require_relative 'sons'
