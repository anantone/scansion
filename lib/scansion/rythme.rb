# frozen_string_literal: true

#
# rythme.rb — caractéristiques rythmiques du vers et tirage accentuel (3.2).
#
# La régularité rythmique n'est pas un jugement : c'est une caractéristique
# mesurable du vers. Ce module la produit :
#   - signature d'un vers = tailles de ses groupes rythmiques en syllabes
#     (signature_mesures : tailles de ses mesures, que note claudel) ;
#   - score de régularité de cette signature (tailles >= 2 RÉPÉTÉES, +1 par
#     répétition, et paires ADJACENTES de même taille >= 2, +1) :
#       [3,3,3,3] -> 6 ; [2,2,3,3] -> 4 ; [2,4,4,2] -> 3 ; [6,3,3] -> 2 ;
#       [1,1,3] -> 0 (taille 1 ignorée) ; [8,3] -> 0.
#   - tirage vers le mètre dominant du poème (règle 3.2, vers contemporain
#     uniquement) : parmi les variantes « e caduc compté » (+e, global ou mot
#     à mot) et « diérèse », celles qui atteignent la cible ; la mieux notée
#     tire le vers. Appliqué dans Scansion::Accents.analyser_lignes. Le choix
#     de chaque e caduc selon le rythme relève de la règle 1.2 b
#     (Scansion::ECaduc).
#
# La QUANTIFICATION de ces caractéristiques (modéliser des aspects du poème
# à partir de ces outils analytiques) n'est pas du ressort de scansion : elle
# vit dans le gem claudel, au-dessus de ce module. L'interprétation de lecture
# (règles dures ou personnelles) reste côté scansion.
#
#   require "scansion/rythme"

require_relative 'syllabification'

module Scansion
  # Caractéristiques rythmiques d'un vers scansionné (voir l'en-tête).
  module Rythme
    # taille minimale des mesures d'un écho de diction (echos_diction)
    ECHO_TAILLE_MIN = 3

    module_function

    # Mots sur lesquels le tirage ne restaure jamais de diérèse (« des dieux »
    # -> de-djø, pas de-di-jø).
    SANS_DIERESE = %w[dieu dieux].freeze

    # Marqueurs d'oralité (registre parlé) : après eux, un mot à e caduc
    # optionnel perd son e (« c'est une promesse » -> sɛ-tyn, pas sɛ-ty-nə),
    # même sous la pression du tirage vers le mètre.
    MARQUEURS_ORALITE = /(?<![[:alpha:]])(?:c['’]est|ya|t['’]es)\s+/i

    # Signature d'un vers = tailles des groupes rythmiques en syllabes
    # (ex. [6, 3, 3]).
    # @param analysis [Scansion::Accents::Analyse] analyse du vers
    # @return [Array<Integer>]
    def signature(analysis)
      analysis.groupes.map(&:taille)
    end

    # Signature par mesures = tailles des mesures en syllabes, d'un accent
    # au suivant (Analyse#mesures, règle 3.5 e : le e posttonique ouvre la
    # mesure suivante, sauf devant une pause). C'est le rythme entendu ;
    # claudel le note. Les règles du vers (tirage 3.2, e caducs 1.2 b)
    # gardent la signature des groupes (.signature).
    # « Comme le vent d'automne bercent mon cœur » (classique) : groupes
    # [4, 3, 4], mesures [4, 2, 5].
    # En vers contemporain (règle 3.5 f, à l'essai), le e posttonique va à
    # la plus courte de ses deux mesures voisines : « la porte qui se ferme
    # en bas », [3, 3, 2] et non [2, 4, 2].
    # +diction+ : les accents de diction ˌ coupent aussi les mesures
    # (règle 3.6 ; identique sans accent de diction). Ces mesures fines
    # vont toujours d'accent à accent : la règle 3.5 f ne les touche pas.
    # @param analysis [Scansion::Accents::Analyse] analyse du vers
    # @return [Array<Integer>]
    def signature_mesures(analysis, diction: false)
      n = analysis.syllabes.size
      return [] if n.zero?

      mesures = analysis.mesures(diction: diction)
      mesures.empty? ? [n] : mesures.map { |debut, fin| fin - debut + 1 }
    end

    # Échos de diction : ce que valent, dans le score des mesures fines, les
    # répétitions qu'un accent de diction crée avec la mesure voisine d'un
    # AUTRE groupe (« ʒy |ˌ ʒə-ʁjɔ̃-nu | si-su-vɑ̃ » : 2+(1+3)+3, le 3 de la
    # coupe répond au 3 qui suit). Chaque paire adjacente de même taille
    # (>= ECHO_TAILLE_MIN) de part et d'autre d'une fin de mesure de groupe, dont un côté
    # au moins est une partie d'une mesure coupée, vaut 2 (une répétition et
    # une paire adjacente, comme dans .score) ; le total ne dépasse pas ce
    # que les mesures fines ajoutent au score des mesures de groupes. Claudel
    # et l'atelier le comptent en entier, le reste des mesures fines à
    # poids_diction. Une paire 2 | 2, facile à obtenir en coupant, n'est pas
    # un écho : elle garde le poids des mesures fines (2026-12-13).
    # @param analysis [Scansion::Accents::Analyse]
    # @param taille_min [Integer] taille de mesure minimale d'un écho
    # @return [Integer]
    def echos_diction(analysis, taille_min: ECHO_TAILLE_MIN)
      return 0 if analysis.diction.to_a.empty?

      # d'accent à accent, comme les mesures fines, pour que chacune de
      # celles-ci tombe dans une mesure de groupe (règle 3.5 f à part)
      groupes = analysis.mesures(equilibre: false)
      fines = analysis.mesures(diction: true)
      return 0 if fines == groupes

      de = ->(m) { groupes.index { |d, f| d <= m[0] && m[1] <= f } }
      parts = fines.map(&de).tally
      paires = fines.each_cons(2).count do |a, b|
        ga = de.call(a)
        gb = de.call(b)
        taille = a[1] - a[0] + 1
        ga != gb && taille >= taille_min && taille == b[1] - b[0] + 1 && (parts[ga] > 1 || parts[gb] > 1)
      end
      gain = score(fines.map { |d, f| f - d + 1 }) - score(groupes.map { |d, f| f - d + 1 })
      [2 * paires, gain].min.clamp(0, nil)
    end

    # Score de régularité rythmique d'une signature (voir en-tête).
    # @param sig [Array<Integer>] signature (voir .signature)
    # @return [Integer]
    def score(sig)
      base = sig.tally.sum { |s, c| s >= 2 && c >= 2 ? c - 1 : 0 }
      bonus = sig.each_cons(2).count { |a, b| a == b && a >= 2 }
      base + bonus
    end

    # Règle 3.2 — tirage d'un vers contemporain vers le mètre dominant du
    # poème (+target+, transmis par analyser_lignes) ; sans cible, ou si le
    # vers l'atteint déjà, le vers reste tel quel (le rythme décide des e
    # caducs dans la règle 1.2 b, Scansion::ECaduc).
    # @param line [String] le vers d'origine
    # @param plain_res [Scansion::Resultat] scansion du vers (mode :contemporain)
    # @param cache [Hash, nil] cache partagé optionnel (voir Scansion.scander_ligne)
    # @param target [Integer, nil] nombre de syllabes cible
    # @return [Scansion::Resultat] le Resultat retenu
    # @private
    def attraction_accent(line, plain_res, cache: nil, target: nil)
      return plain_res unless plain_res.aligne && target && target > plain_res.syllabes

      tirer_vers_cible(line, plain_res, target, cache: cache)
    end

    # Tirage vers un nombre de syllabes cible (mètre dominant du poème) :
    # on essaie les variantes « +e global », « +diérèse », combinée, et mot à
    # mot, mais seules celles qui ATTEIGNENT la cible sont retenues.
    def tirer_vers_cible(line, plain_res, target, cache: nil)
      candidats = variantes(line, cache).map(&:last).select { |v| v.aligne && v.syllabes == target }
      # atteindre la cible (mètre dominant du poème) est en soi la
      # justification rythmique : parmi les variantes qui l'atteignent,
      # on prend la mieux notée, même si son score de groupes est inférieur
      # au plain (ex. « une caresse qui produit » -> 8, pas 6 en 3-3)
      candidats.max_by { |v| score_de(v, line, contemporain: true) } || plain_res
    end

    # Variantes de tirage d'un vers, dans l'ordre : globales (« +e »,
    # « +diérèse », puis combinée si +combinee+), puis « +e » mot à mot sur
    # chaque candidat. Pas de diérèse sur SANS_DIERESE (« des dieux »).
    # @return [Array<(String, Scansion::Resultat)>] paires [étiquette, Resultat]
    def variantes(line, cache, combinee: true)
      sans_dierese = Scansion.mots_de(line).intersect?(SANS_DIERESE)
      globales = [[false, true], [true, false], [true, true]]
      globales = globales.first(2) unless combinee
      out = globales.filter_map do |dier, ce|
        next if dier && sans_dierese

        ["#{'+diérèse' if dier}#{'+e' if ce}",
         Scansion.scander_ligne(line, dierese: dier, compter_e_muet: ce, cache: cache)]
      end
      out + candidats_e_muet(line).map do |k, w|
        ["+e:#{w}", Scansion.scander_ligne(line, dierese: false, indices_e_elagage: [k], cache: cache)]
      end
    end

    # Score rythmique d'un Resultat : signature des groupes de son analyse
    # accentuelle (Scansion::Accents.analyser_resultat). `contemporain: true`
    # note les groupes avec les règles du vers contemporain (3.3 f).
    # @private
    def score_de(res, line, contemporain: false)
      score(signature(Scansion::Accents.analyser_resultat(res, line, contemporain: contemporain)))
    end

    # Indices des mots qui suivent un marqueur d'oralité (« c'est une » ->
    # sɛ-tyn) : leur e reste muet, même sous le tirage (ECaduc, 3.2). Le même
    # mot ailleurs dans le vers garde sa règle. +mots+ : Scansion.mots_de(norm).
    # @private
    def indices_apres_marqueur(norm, mots)
      return [] unless norm.match?(MARQUEURS_ORALITE) # le cas courant : pas de regex par mot

      debuts = []
      norm.downcase.gsub(/['’-]/, ' ').scan(/[a-zà-ÿœ]+/u) { debuts << Regexp.last_match.begin(0) }
      return [] unless debuts.size == mots.size

      fins = []
      norm.scan(MARQUEURS_ORALITE) { fins << Regexp.last_match.end(0) }
      fins.filter_map { |f| debuts.index(f) }
    end

    # Candidats à un « +e » ciblé, [indice, mot] : terminaison en -e/-es/-ex
    # avec un schwa non fixe (pas les monosyllabes grammaticaux le/de/me…),
    # ni en fin de vers, ni devant une pause, ni après un marqueur
    # d'oralité (« c'est une » -> sɛ-tyn). Par occurrence : chaque variante
    # ne compte que le e de ce mot-là.
    def candidats_e_muet(line)
      norm = Scansion.normaliser_entree(line)
      mots = Scansion.mots_de(norm)
      paused = Scansion.marques_pause(norm, mots)
      apres = indices_apres_marqueur(norm, mots)
      mots.each_index.filter_map do |k|
        w = mots[k]
        next unless w.match?(/e[sx]?\z/i) && !Scansion::SCHWA_STABLE.include?(w)
        next if k == mots.size - 1 || paused[k] || apres.include?(k)

        [k, w]
      end
    end

    # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
    private_class_method :tirer_vers_cible, :variantes, :candidats_e_muet
  end
end

# Dépendance mutuelle (appels à l'exécution seulement) : chargée après la
# définition du module, et seulement si l'autre fichier ne l'a pas déjà fait,
# pour éviter l'avertissement « circular require ».
require_relative 'accents' unless defined?(Scansion::Accents)
