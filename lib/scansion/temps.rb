# frozen_string_literal: true

#
# temps.rb — couche des TEMPS (pulsation du vers), par-dessus les groupes
# rythmiques et les accents de mot de Scansion::Accents.
#
# Modèle (docs/scansion_rules.txt, 3.5) :
#   1. Chaque accent de groupe (ˈ) est un temps, fixe. Pour l'instant, ce
#      sont les seuls temps : les règles 2 à 4 (temps intercalés) sont
#      désactivées (TEMPS_INTERCALES), le lot 4 corrigé les ayant réfutées.
#   2. Entre deux accents de groupe, les temps tombent toutes les deux
#      syllabes (parfois trois), comptées à rebours depuis l'accent de
#      groupe.
#   3. Syllabes candidates, de la plus forte à la plus faible : la négation
#      (« pas »), l'accent de mot ˌ ; la première syllabe d'un mot de deux
#      syllabes ou plus (MA-tinée, PA-radoxe, DE-viens) ; la finale d'un
#      verbe fini ; une conjonction ou un indéfini adjectif (« Et PUIS »,
#      « la MÊ-me »). Un schwa ne porte un temps qu'en première syllabe de
#      mot ; jamais un e posttonique. Un mot fonctionnel d'une syllabe qui
#      mène à la tête de son groupe n'en porte jamais (« il n'a PAS », « par
#      la volonTÉ »).
#   4. Deux temps côte à côte (heurt) sont évités : un ˌ juste avant un
#      accent de groupe cède le temps à l'initiale du mot (« tu DE-viens
#      VIEUX »).
#   5. Une MESURE finit sur son temps : la coupe de mesure tombe juste après
#      chaque temps, y compris à l'intérieur d'un mot (« souf / fles »,
#      « pa / radoxe »), sauf devant une ponctuation, où elle attend la fin du e
#      posttonique (coupe lyrique : « rose, / »). Les coupes de mesure se
#      déduisent donc des temps ; la transcription (Analyse#notation_temps) marque
#      les temps (ˈ), les groupes (|) et, sous avec_diction, les accents de
#      diction (ˌ).
#
# Le choix se fait segment par segment (entre deux accents de groupe, ou
# entre le début du vers et le premier accent) en minimisant
#   Σ coût(écart entre temps voisins) − Σ poids(syllabes choisies).

module Scansion
  # Couche des temps de Scansion::Accents (voir l'en-tête de ce fichier).
  module Accents
    # poids d'une syllabe candidate (règle 3)
    POIDS_NEGATION = 3.0
    POIDS_ACCENT_MOT = 3.0
    POIDS_INITIALE = 2.0
    POIDS_VERBE = 1.0
    POIDS_FONCTIONNEL = 0.5
    POIDS_SCHWA = -0.5 # s'ajoute : un schwa initial est un temps faible
    # mots fonctionnels qui ne prennent jamais de temps propre
    ATONES = %w[le la les l un une du des au aux de d à en et ou ni que qu ne n se s me m te t].freeze
    # coût d'un écart de n syllabes entre deux temps (n = 1 : heurt)
    COUT_ECART = { 1 => 4.0, 2 => 0.0, 3 => 1.0, 4 => 3.0 }.freeze
    # Temps intercalés entre les accents de groupe (règles 2 à 4 ci-dessus) :
    # DÉSACTIVÉS. Sur le lot 4 corrigé (29/11/2026), ils ajoutaient plus
    # d'erreurs qu'ils n'en corrigeaient (181 vers : 67 d'accord avec, 108
    # avec les seuls accents de groupe) ; le lecteur laisse jusqu'à 5
    # syllabes inaccentuées et ne marque que 2 à 5 temps libres pour 100
    # syllabes. Les temps libres sont à reprendre par règles mesurées.
    TEMPS_INTERCALES = false
    # Essai (2026-12-08), DÉSACTIVÉ (nil) jusqu'à plus de lectures relues : une
    # longue suite inaccentuée reçoit un temps. Entre deux temps (ou du début
    # du vers au premier), SUITE_LONGUE syllabes inaccentuées ou plus : un
    # temps sur la meilleure candidate (poids de la règle 3), à égalité la
    # plus proche du milieu, ni juste avant ni juste après un temps ; on
    # recommence tant qu'une suite reste aussi longue. Mesuré avec 5 sur le
    # lot 4 et les lots de l'atelier : 106 -> 110 et 37 -> 38 vers en
    # accord, mais 17 seulement des 54 temps ajoutés tombent sur un temps du
    # lecteur (14 ailleurs dans la même suite, 23 dans une suite qu'il
    # laisse sans temps). Avec 6 : 1 sur 13 ; avec les seules candidates
    # fortes (poids >= 2) : 8 sur 41.
    SUITE_LONGUE = nil

    class << self
      private

      # Indices (0-based) des syllabes portant un temps.
      # @param tokens [Array<Token>] mots avec leurs indices de syllabes
      # @param syls [Array<String>] syllabes IPA
      # @param groups [Array<Groupe>] groupes, accents placés
      # @param wacc [Array<Integer>] accents de mot ˌ
      # @return [Array<Integer>]
      def temps(tokens, syls, groups, wacc)
        fixes = groups.filter_map(&:accent).uniq.sort
        return fixes if fixes.empty?
        return temps_suites_longues(fixes, tokens, syls, groups, wacc) unless TEMPS_INTERCALES

        poids = poids_temps(tokens, syls, wacc)
        proclitiques(groups, syls).each { |i| poids[i] = nil if i < poids.size }
        temps = fixes.dup
        ([-1] + fixes).each_cons(2) do |gauche, droite|
          temps.concat(segment_temps(gauche, droite, poids))
        end
        temps.sort
      end

      # Accents de groupe, plus un temps dans chaque suite inaccentuée d'au
      # moins SUITE_LONGUE syllabes (voir la constante).
      def temps_suites_longues(fixes, tokens, syls, groups, wacc)
        return fixes unless SUITE_LONGUE

        poids = nil
        temps = fixes.dup
        loop do
          bornes = ([-1] + temps.sort).each_cons(2).find { |g, d| d - g - 1 >= SUITE_LONGUE }
          break unless bornes

          poids ||= poids_temps(tokens, syls, wacc).tap do |p|
            proclitiques(groups, syls).each { |i| p[i] = nil if i < p.size }
          end
          choix = temps_de_suite(*bornes, poids)
          break unless choix

          temps << choix
        end
        temps.sort
      end

      # Meilleure candidate strictement entre +gauche+ et +droite+, à deux
      # syllabes au moins de chacun (sauf du début du vers), ou nil.
      def temps_de_suite(gauche, droite, poids)
        debut = gauche.negative? ? 0 : gauche + 2
        candidates = (debut..(droite - 2)).reject { |i| poids[i].nil? }
        milieu = (gauche + droite) / 2.0
        candidates.max_by { |i| [poids[i], -(i - milieu).abs] }
      end

      # poids de chaque syllabe candidate (nil = ne peut pas porter de temps)
      def poids_temps(tokens, syls, wacc)
        poids = Array.new(syls.size)
        syls.each_index { |i| poids[i] = 0.0 if porte_accent?(syls[i]) }
        tokens.each do |t|
          next unless t.nature == :mot && t.debut && t.fin && t.fin >= t.debut && t.debut < syls.size

          candidats_du_mot(t, syls, wacc).each do |i, p|
            poids[i] = [poids[i] || -Float::INFINITY, p].max
          end
        end
        interdits(tokens, syls).each { |i| poids[i] = nil }
        poids
      end

      # Syllabes des mots fonctionnels d'une syllabe (e final compris :
      # « celle ») qui MÈNENT à la tête de leur groupe, mot plein ou négation
      # (« il n'a pas », « par la volonté », « dans le souffle », « celle qui
      # hurle ») : ils vont vers l'accent du groupe et ne portent pas de
      # temps. La négation garde le sien.
      def proclitiques(groups, syls)
        groups.flat_map do |g|
          mots = g.tokens.select { |t| t.nature == :mot && t.debut && t.fin }
          tete = mots.rindex { |t| !fonctionnel_entier?(t) || negation?(t) }
          next [] unless tete

          mots[0...tete].select { |t| proclitique?(t) && monosyllabe?(t, syls) }
                        .flat_map { |t| (t.debut..t.fin).to_a }
        end
      end

      # mot fonctionnel, hors négation, indéfinis adjectifs (« la même
      # matinée ») et conjonctions (« Et puis tu deviens vieux » : et, que…
      # sont déjà atones, puis, mais, quand peuvent porter un temps)
      def proclitique?(tok)
        head = tete_de(tok).to_s.downcase
        fonctionnel_entier?(tok) && !negation?(tok) && !INDEFINIS.key?(head) && !CONJONCTIONS.key?(head)
      end

      # une seule syllabe accentuable (« il », « celle » sɛ-lə)
      def monosyllabe?(tok, syls)
        ((tok.debut + 1)..tok.fin).none? { |i| porte_accent?(syls[i]) }
      end

      def fonctionnel_entier?(tok) = morceaux(tok).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) }

      def negation?(tok)
        head = tete_de(tok).to_s.downcase
        NEGATIONS.include?(head) || NEGATIONS_APRES_VERBE.include?(head)
      end

      # syllabes qui ne portent jamais de temps : les atones d'une syllabe
      # (articles, de, à, ne…) ; un schwa hors première syllabe de mot
      # (règle 3)
      def interdits(tokens, syls)
        mots = tokens.select { |t| t.nature == :mot && t.debut }
        atone = ->(t) { ATONES.include?(tete_de(t).to_s.downcase) }
        out = mots.select { |t| t.fin == t.debut && atone.call(t) }.map(&:debut)
        syls.each_index do |i|
          next unless noyau(syls[i]) == SCHWA

          out << i unless mots.any? { |t| t.debut == i && !atone.call(t) }
        end
        out
      end

      # [[indice, poids], ...] pour un mot
      def candidats_du_mot(tok, syls, wacc)
        head = tete_de(tok).to_s.downcase
        fin = [tok.fin, syls.size - 1].min
        tonique = fin
        tonique -= 1 while tonique > tok.debut && !porte_accent?(syls[tonique])
        out = []
        if negation?(tok)
          out << [tonique, POIDS_NEGATION]
        elsif fonctionnel_entier?(tok)
          out << [tonique, POIDS_FONCTIONNEL] unless ATONES.include?(head)
        else
          out << [tonique, POIDS_ACCENT_MOT] if wacc.include?(tonique)
          out << [tonique, POIDS_VERBE] if tete_verbe_fini?(head)
          if tonique > tok.debut
            initiale = tok.debut
            out << [initiale, POIDS_INITIALE + (noyau(syls[initiale]) == SCHWA ? POIDS_SCHWA : 0.0)]
          end
        end
        out.reject { |i, _| noyau(syls[i]).empty? }
      end

      # Temps choisis strictement entre +gauche+ (accent de groupe, ou -1 =
      # début du vers) et +droite+ (accent de groupe suivant).
      def segment_temps(gauche, droite, poids)
        positions = ((gauche + 1)...droite).reject { |i| poids[i].nil? }
        # meilleur[j] = [coût, temps] du meilleur choix pour (gauche, positions[j]] avec un temps en positions[j]
        best = {}
        noeuds = [gauche] + positions
        noeuds.each_with_index do |pos, j|
          if j.zero?
            best[pos] = [0.0, []]
            next
          end
          best[pos] = noeuds[0...j].map do |prec|
            c, t = best[prec]
            [c + cout_ecart(prec, pos, droite) - poids[pos], t + [pos]]
          end.min_by(&:first)
        end
        noeuds.map { |prec| [best[prec][0] + cout_ecart(prec, droite, droite), best[prec][1]] }
              .min_by(&:first)[1]
      end

      # coût de l'écart entre deux temps voisins (règle 2) ; un départ en
      # début de vers (prec = -1) ne heurte rien. Le léger supplément des
      # écarts impairs près de l'accent de groupe fait compter à rebours.
      def cout_ecart(prec, pos, droite)
        n = pos - prec
        return 0.0 if prec.negative? && n == 1

        base = COUT_ECART.fetch(n) { 2.0 * n - 5.0 }
        base += 0.01 / (1 + droite - pos) if n.odd? && n > 1
        base
      end
    end
  end
end
