# frozen_string_literal: true

#
# classique.rb — couche de règles CLASSIQUES du gem scansion (vers mesurés :
# alexandrins, octosyllabes…). Le cœur partagé (espeak-ng, alignement,
# compte de syllabes) reste dans syllabification.rb ; ce fichier regroupe
# uniquement les règles de tirage propres au vers classique :
#   - detecter_mode : détection du régime d'un texte (mode :auto) —
#     :classique si une écrasante majorité de vers (1re passe, e muet
#     compté) tombent sur un mètre PAIR [6, 8, 10, 12] (signature du vers
#     classique : répétition de longueurs paires) ET sur des RIMES STRICTES
#     de fin de vers (les vers classiques riment ; un poème d'octosyllabes
#     sans rimes de fin de vers est du contemporain) ; :contemporain sinon ;
#   - cle_rime : clé de rime stricte de fin de vers (utilisée par detecter_mode) ;
#   - schema_periodique / cibles_du_schema : motif de longueurs qui se répète
#     (strophes à mètres mêlés : 4-4-3, 5-5-7, 10-4-6-10…), signe de vers
#     mesuré pour detecter_mode et longueur visée par chaque vers ;
#   - metre_du_contexte : mètre dominant chez les vers voisins ;
#   - metre_dominant / corriger_cibles : mètre visé par un vers court ;
#   - ligne_auto / rescanner : re-scan d'un vers hors mètre en mode classique
#     (diérèse globale, e des -re comptés, ciblage mot à mot dans l'ordre
#     des diérèses usuelles, paires) ;
#   - tirer_vers_metre : tirage d'un vers contemporain régulier vers le mètre
#     dominant du poème (règle 3.1, mode contemporain seulement).
# Aucune règle de vers libre ne vit ici.

module Scansion
  # Règles propres au vers classique/mesuré (voir l'en-tête du fichier) :
  # tirage vers le mètre, diérèses, e des -re comptés.
  # Les règles du vers contemporain (e caduc, groupement, tirage 3.2) vivent
  # dans syllabification.rb, accents.rb et rythme.rb.
  module Classique
    module_function

    # Table des voyelles nasales précomposées -> voyelle orale.
    NASALES = { 'ã' => 'a', 'ẽ' => 'e', 'ĩ' => 'i', 'õ' => 'o', 'ũ' => 'u' }.freeze

    # Clé de rime STRICTE de fin de vers : depuis la voyelle de la dernière
    # syllabe jusqu'à la fin du vers. Normalisations : tilde combinant
    # retiré (ɑ̃ -> ɑ), a/ɑ unifiés, voyelles nasales précomposées aplaties,
    # m/n final ignoré — « âme » -> a, « ame » -> a, « carrée » -> e,
    # « arrêté » -> e, « port » -> ɔʁ.
    # @param res [Scansion::Resultat] résultat de scander_ligne (aligné)
    # @return [String, nil]
    def cle_rime(res)
      syl = res.phones.split('-').last.to_s
      voy = /[#{Scansion::PHONEME_VOYELLE.source.delete('[]')}]/o
      i = syl.index(voy)
      return nil unless i

      k = syl[i..].gsub(/̃/, '') # tilde combinant -> voyelle orale
      k = k.tr('ɑ', 'a')         # a et ɑ : même phonème
      k = k.gsub(/[ãẽĩõũ]/) { |m| NASALES[m] }
      k.sub(/[mn]\z/, '')        # -am/-an final == voyelle nasale
    end

    # Détection du régime d'un texte (mode :auto). counts : décomptes de
    # syllabes par ligne (1re passe, e muet compté ; nil pour les lignes
    # vides ou non alignées). keys : clés de rime de fin de vers (voir
    # .cle_rime). :classique si au moins `meter_threshold` des vers tombent
    # sur un mètre pair [6, 8, 10, 12] — la signature du vers classique est la
    # RÉPÉTITION de longueurs paires —, ou si les longueurs suivent un motif
    # qui se répète (.schema_periodique : strophes à mètres mêlés, mètre
    # impair), ET si au moins `rhyme_threshold` des
    # vers participent à une rime de fin de vers (critère appliqué seulement
    # à partir de 4 vers) ; :contemporain sinon (comptes impairs, irrégularité
    # de vers en vers, absence de rimes).
    # @private
    def detecter_mode(counts, keys: nil, meter_threshold: 0.7, rhyme_threshold: 0.7)
      cs = counts.compact
      return :contemporain if cs.empty?

      evens = cs.count { |c| Scansion::METRES.include?(c) }
      return :contemporain if evens.to_f / cs.size < meter_threshold && !schema_periodique(counts)

      if keys && keys.compact.size >= 4
        ks = keys.compact
        tally = ks.tally
        rhymed = ks.count { |k| tally[k] >= 2 }
        return :contemporain if rhymed.to_f / ks.size < rhyme_threshold
      end
      :classique
    end

    PERIODE_MAX = 16 # vers par motif, au plus (strophe et refrain compris)

    # Motif de longueurs qui se répète tous les p vers (1re passe), ou nil.
    # Les vers arrivent sans les lignes vides : la strophe se reconnaît à la
    # période (« Chanson d'automne » : 4-4-3 tous les 3 vers ; « L'Invitation
    # au voyage » : douze vers 5-5-7 et le refrain 7-7, tous les 14 ; « Le Pont
    # Mirabeau » : 10-4-6-10 et 7-7, tous les 6). Score de la période p : part
    # des vers i qui ont la longueur du vers i + p (au moins 6 paires, le motif
    # vu deux fois) ; on retient la plus courte période dont le score approche
    # le meilleur (à `tolerance` près), si ce meilleur atteint `seuil`.
    # Cible de chaque position du motif : la longueur où le plus de vers de
    # cette position sont déjà, puis, à égalité, celle que le plus de vers
    # ATTEIGNENT — déjà dessus, ou une syllabe en dessous (une diérèse, un e
    # compté : « Des violons », 3, vise le 4 des autres) ; nil si moins de la
    # moitié des vers l'atteignent. Préférer la longueur que les vers
    # atteignent tirait des octosyllabes vers 9 dès que quelques vers étaient
    # sur-comptés à la 1re passe (graphies anciennes, e comptés).
    # Un vers compté 0 (ponctuation seule…) est laissé hors du motif.
    # @param counts [Array<Integer, nil>] décomptes de la 1re passe
    # @return [Hash, nil] { periode: p, cibles: [longueur ou nil] * p }
    # @private
    def schema_periodique(counts, seuil: 0.75, tolerance: 0.05)
      counts = counts.map { |c| c&.positive? ? c : nil } # un vers sans syllabe n'a pas de mètre
      n = counts.size
      scores = {}
      (2..PERIODE_MAX).each do |p|
        break if n < 2 * p

        paires = (0...(n - p)).select { |i| counts[i] && counts[i + p] }
        next if paires.size < 6

        scores[p] = paires.count { |i| counts[i] == counts[i + p] }.to_f / paires.size
      end
      return nil if scores.empty? || scores.values.max < seuil

      p = scores.keys.find { |k| scores[k] >= scores.values.max - tolerance }
      cibles = (0...p).map do |k|
        vals = counts.each_with_index.filter_map { |c, i| c if c && i % p == k }
        cible_de_position(vals)
      end
      { periode: p, cibles: cibles }
    end

    # Voir .schema_periodique.
    # @private
    def cible_de_position(vals)
      return nil if vals.empty?

      v, (_exacts, atteints) = vals.flat_map { |x| [x, x + 1] }.uniq
                                   .map { |x| [x, [vals.count(x), vals.count { |c| c == x || c + 1 == x }]] }
                                   .max_by { |_x, score| score }
      atteints * 2 > vals.size ? v : nil
    end

    # Longueur visée par chaque vers d'après .schema_periodique, ou nil : pour
    # un motif à mètres mêlés, ou d'un mètre impair. Un poème isométrique en
    # mètre pair (alexandrins, octosyllabes…) garde la règle générale de
    # .ligne_auto (viser un mètre de METRES).
    # @return [Array<Integer, nil>] une cible par vers
    # @private
    def cibles_du_schema(counts)
      s = schema_periodique(counts)
      aucune = Array.new(counts.size)
      return aucune unless s

      s[:cibles] = corriger_cibles(s[:cibles], metre_dominant(counts))
      longueurs = s[:cibles].compact.uniq
      return aucune if longueurs.empty? || (longueurs.size == 1 && Scansion::METRES.include?(longueurs.first))

      counts.each_index.map { |i| s[:cibles][i % s[:periode]] }
    end

    # Cibles d'un motif dominé par un mètre pair M — le mètre dominant du
    # poème (+dominant+, .metre_dominant), sinon le mètre pair de plus de la
    # moitié des positions : une position à M-2, M-1 ou M+1 vise M. Ce sont
    # presque toujours des diérèses ou des e manqués (ou comptés en trop) à
    # la 1re passe qui se répètent (un refrain « Pleure, pleure, mon
    # violon », 7, dans des octosyllabes), et non une strophe à mètres
    # mêlés, dont les longueurs s'écartent plus (12/8, 8/4, 5-5-7). Si le
    # re-scan n'atteint pas M, le vers garde son compte (.ligne_auto).
    # @private
    def corriger_cibles(cibles, dominant = nil)
      m, n = cibles.compact.tally.max_by { |_k, v| v }
      m = dominant if dominant
      return cibles unless m && Scansion::METRES.include?(m) && (dominant || n * 2 > cibles.size)

      cibles.map { |c| c && [m - 2, m - 1, m + 1].include?(c) ? m : c }
    end

    # Mètre dominant du contexte (vers voisins) : la valeur de METRES la plus
    # fréquente parmi les voisins, si au moins 70 % d'entre eux sont sur un
    # mètre de METRES, tous mètres confondus (pas forcément le même).
    # Sert à « tirer » un vers contemporain régulier vers le mètre du poème
    # (ex. octosyllabe : un vers de 7 tire l'e caduc pour faire 8).
    # @private
    def metre_du_contexte(counts, idx, window: 5, threshold: 0.7)
      lo = [idx - window, 0].max
      hi = [idx + window, counts.size - 1].min
      # le vers lui-même ôté par sa position, avant de laisser les lignes
      # vides (nil) : ôté après compact, c'était un voisin qui partait dès
      # qu'une ligne vide précédait le vers dans la fenêtre
      neigh = (lo..hi).filter_map { |j| counts[j] unless j == idx }
      return nil if neigh.empty?

      meters = neigh.select { |c| Scansion::METRES.include?(c) }
      return nil if meters.size.to_f / neigh.size < threshold

      meters.tally.max_by { |_k, v| v }&.first
    end

    # Mots d’une ligne candidats à un « +1 » en contexte classique : diérèse
    # (règle 1.12) OU e final compté d’un mot en -re (re_prononce?).
    # Ordre d'essai (.priorite_candidat) : les diérèses usuelles du vers
    # classique d'abord, puis les « ie » le plus souvent synérèses (vierge,
    # premier, ciel), « hier » en dernier.
    # @private
    def mots_candidats_plus_un(line)
      mots = Scansion.mots_de(Scansion.normaliser_entree(line)).select do |w|
        w.match?(Scansion::MOT_DIERESE) || w.sub(/s\z/, '').end_with?('re') ||
          w.match?(/[cgq]u?e[sx]?\z/) || w.end_with?('ent')
      end
      mots.uniq.each_with_index.sort_by { |w, k| [priorite_candidat(w), k] }.map(&:first)
    end

    # Diérèses usuelles du vers classique (Cornulier, Mazaleyrat) : -ion,
    # -ieux, -iant/-ient (hors vient, tient), -ient-/-ienc- (orient, science),
    # i + a/o, u et ou + voyelle, famille de « ruine ».
    DIERESE_USUELLE = /[^aeiouy](?:i(?:ons?\z|ons?[^a-z]|eux|euse|ant|ent\z|en[tc]|[aàâoô])|u[eéèêa])|ou[aeéèiï]|
                       \A(?:b?ruin|bruir|suicid)/x # famille de « ruine » (UI_DIERESE_CLASSIQUE)
    # Synérèses ordinaires malgré la graphie.
    SYNERESE_USUELLE = /\A(?:vieux|mieux|cieux|dieux?|adieux?|lieux?|yeux|essieux|monsieur|messieurs|oui|
                           bien|rien|sien|tien|mien|chiens?|pieds?|ciel|miel|fiel|pierres?|
                           premi[eè]re?s?|derni[eè]re?s?)\z|[vt]ien/x

    # 0 : diérèse usuelle ou autre candidat (-re, -ent) ; 1 : diérèse rare ;
    # 2 : « hier ».
    def priorite_candidat(mot)
      return 2 if mot == 'hier'
      return 1 if mot.match?(SYNERESE_USUELLE)
      return 0 if mot.match?(DIERESE_USUELLE) || !mot.match?(Scansion::MOT_DIERESE)

      1
    end

    # Re-scan (mode classique) d'un vers dont le compte brut (1re passe) ne
    # tombe pas sur un mètre pair : diérèse globale + e des -re comptés,
    # e des -re seuls, puis ciblage mot à mot (e compté devant pause partout).
    # On retient la première variante alignée qui tombe sur la longueur visée.
    # +cible+ (.cibles_du_schema) : dans un poème à motif de longueurs, le
    # vers vise la longueur de sa position dans le motif, et non un mètre
    # pair (« Des violons » -> 4 dans « Chanson d'automne »).
    # +dominant+ (.metre_dominant) : dans un poème isométrique, un vers qu'il
    # manque d'une ou deux syllabes pour atteindre ce mètre le vise d'abord,
    # même s'il tombe déjà sur un autre mètre pair (« Ils voyaient se ruer,
    # effrayants, ténébreux », 10 sans diérèse -> 12 dans des alexandrins).
    # Un vers déjà sur un mètre pair qui vise une autre longueur (cible ou
    # mètre dominant) est re-scanné en +strict+ (voir .rescanner).
    # Une 1re passe non alignée (louange -> lwɑ̃) est re-scannée elle aussi.
    # @private
    def ligne_auto(line, premiere_passe, cache: nil, cible: nil, dominant: nil)
      r = premiere_passe
      # vers déjà sur un mètre pair : aucune synérèse usuelle n'est scindée
      # (« Dieu ! qui veux bien », 10, ne fait pas di-jø … bi-jɛ̃)
      strict = r.aligne && Scansion::METRES.include?(r.syllabes)
      if cible
        return r if r.aligne && r.syllabes == cible

        return rescanner(line, ->(n) { n == cible }, cache, strict: strict) || r
      end
      if dominant && (!r.aligne || (1..2).cover?(dominant - r.syllabes))
        vise_dominant = rescanner(line, ->(n) { n == dominant }, cache, strict: strict)
        return vise_dominant if vise_dominant
      end
      return r if r.aligne && Scansion::METRES.include?(r.syllabes)

      rescanner(line, ->(n) { Scansion::METRES.include?(n) }, cache) || r
    end

    # Variantes du re-scan classique (voir .ligne_auto), dans l'ordre ; la
    # première alignée dont le compte satisfait +vise+, ou nil. +strict+
    # (vers déjà sur un mètre pair) : aucune synérèse usuelle
    # (SYNERESE_USUELLE, « hier ») n'est scindée, ni à l'étape 1 ni mot à
    # mot, et pas de licence d'élision.
    def rescanner(line, vise, cache, strict: false)
      ok = ->(x) { x.aligne && vise.call(x.syllabes) }
      candidats = mots_candidats_plus_un(line)
      candidats = candidats.reject { |w| priorite_candidat(w) == 2 || w.match?(SYNERESE_USUELLE) } if strict
      # 1) diérèse globale + e des -re comptés (contexte classique) ; ici
      #    comme partout en classique, la pause ne fait pas taire le e
      #    (pause_e, règle 1.5 a) ; en +strict+, sur les seuls candidats
      dierese_globale = strict ? candidats.select { |w| w.match?(Scansion::MOT_DIERESE) } : nil
      r = Scansion.scander_ligne(line, dierese: true, mots_dierese: dierese_globale, pause_e: true, cache: cache)
      return r if ok.call(r)

      # 2) e des -re comptés, aucune diérèse
      r = Scansion.scander_ligne(line, dierese: true, mots_dierese: [], pause_e: true, cache: cache)
      return r if ok.call(r)

      # 3) ciblage mot à mot : diérèse sur w seul (e des -re tous comptés),
      #    puis diérèse + e de -re sur w seul
      candidats.each do |w|
        combos = [[w, nil, nil], [w, [w], nil]]
        combos << [w, nil, [w]] if w.end_with?('ent')
        combos.each do |dw, cw, ew|
          r = Scansion.scander_ligne(line, dierese: true, mots_dierese: dw, pause_e: true,
                                           mots_re: cw, mots_ent: ew, cache: cache)
          return r if ok.call(r)
        end
      end
      # 3 bis) deux diérèses : paires de diérèses usuelles (lueurs
      #    orientales, souriant … radieux), e des -re tous comptés ; jamais
      #    une diérèse rare (lieux, dernière : un vers partagé de Racine,
      #    10, ne doit pas devenir 12)
      candidats.select { |w| priorite_candidat(w).zero? && w.match?(Scansion::MOT_DIERESE) }
               .first(6).combination(2).each do |paire|
        r = Scansion.scander_ligne(line, dierese: true, mots_dierese: paire, pause_e: true, cache: cache)
        return r if ok.call(r)
      end
      # 4) licence classique : un nom propre (ou « certes ») en -es élide son e
      #    devant une voyelle (Jean-Jacques au, certes ! il) — règle 3.4 c
      (strict ? [] : candidats_elision(line)).each do |w|
        r = Scansion.scander_ligne(line, dierese: true, mots_dierese: [], pause_e: true,
                                         elide_words: [w], cache: cache)
        return r if ok.call(r)
      end
      nil
    end

    # Mètre dominant d'un poème isométrique (1re passe) : la valeur de
    # METRES qui fait au moins +seuil+ des vers comptés, ou nil (moins de 4
    # vers, ou pas de mètre majoritaire). Sert de cible à .ligne_auto. Les
    # mètres impairs n'y sont pas : une strophe dont la 1re passe manque
    # partout la même diérèse (11, 11, 10, 11) viserait 11.
    # @private
    def metre_dominant(counts, seuil: 0.5)
      cs = counts.compact
      return nil if cs.size < 4

      m, n = cs.select { |c| Scansion::METRES.include?(c) }.tally.max_by { |_k, v| v }
      m if n && n >= seuil * cs.size
    end

    # Mots en -es qu'un poète classique peut élider devant une voyelle : noms
    # propres (écrits avec majuscule dans le vers, hors premier mot ; mots_de
    # met en minuscules) et « certes ».
    # @private
    def candidats_elision(line)
      words = Scansion.mots_de(Scansion.normaliser_entree(line))
      words.each_cons(2).with_index(1).filter_map do |(w, nxt), k|
        w if w.match?(/(?:[^aeiouyéè]|[gq]u)es\z/) && Scansion.elide_devant?(nxt) &&
             (w == 'certes' || (k > 1 && line.match?(/(?<![[:alpha:]])#{Regexp.escape(w.capitalize)}(?![[:alpha:]])/)))
      end
    end

    # Règle 3.1 — tirage contextuel vers le mètre : en mode contemporain, un
    # vers hors mètre est re-scanné avec l'e caduc compté (sans diérèse) quand
    # au moins 70 % des vers voisins sont sur un mètre pair, M étant le plus
    # fréquent (.metre_du_contexte) ; retenu si le résultat fait
    # exactement M (« les gouttes du dernier envol » -> 8).
    # Retourne le Resultat tiré, ou nil.
    # @private
    def tirer_vers_metre(line, counts, idx, cache: nil)
      m = metre_du_contexte(counts, idx)
      return nil unless m

      r2 = Scansion.scander_ligne(line, dierese: false, cache: cache, compter_e_muet: true)
      r2 if r2.aligne && r2.syllabes == m
    end

    # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
    private_class_method :priorite_candidat, :rescanner
  end
end
