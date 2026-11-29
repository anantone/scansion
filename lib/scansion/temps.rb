# frozen_string_literal: true

#
# temps.rb — couche des TEMPS (pulsation du vers), par-dessus les groupes
# rythmiques et les accents de mot de Scansion::Accents.
#
# Modèle (docs/scansion_rules.txt, 3.5) :
#   1. Chaque accent de groupe (ˈ) est un temps, fixe.
#   2. Entre deux accents de groupe, les temps tombent toutes les deux
#      syllabes (parfois trois), comptées à rebours depuis l'accent de
#      groupe.
#   3. Syllabes candidates, de la plus forte à la plus faible : la négation
#      (« pas »), l'accent de mot ˌ ; la première syllabe d'un mot de deux
#      syllabes ou plus (MA-tinée, PA-radoxe, DE-viens) ; la finale d'un
#      verbe fini ; un mot fonctionnel accentuable (« sa croissance, ma
#      croyance », « et ce n'est pas »). Un schwa ne porte un temps qu'en
#      première syllabe de mot ; jamais un e posttonique.
#   4. Deux temps côte à côte (heurt) sont évités : un ˌ juste avant un
#      accent de groupe cède le temps à l'initiale du mot (« tu DE-viens
#      VIEUX »).
#   5. Une MESURE finit sur son temps : la coupe de mesure tombe juste après
#      chaque temps, y compris à l'intérieur d'un mot (« souf / fles »,
#      « pa / radoxe »). Les coupes de mesure se déduisent donc des temps.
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

    class << self
      private

      # Indices (0-based) des syllabes portant un temps.
      # @param tokens [Array<Token>] mots avec leurs indices de syllabes
      # @param syls [Array<String>] syllabes IPA
      # @param groups [Array<Group>] groupes, accents placés
      # @param wacc [Array<Integer>] accents de mot ˌ
      # @return [Array<Integer>]
      def beats(tokens, syls, groups, wacc)
        fixes = groups.filter_map(&:accent).uniq.sort
        return [] if fixes.empty?

        poids = poids_temps(tokens, syls, wacc)
        temps = fixes.dup
        ([-1] + fixes).each_cons(2) do |gauche, droite|
          temps.concat(segment_temps(gauche, droite, poids))
        end
        temps.sort
      end

      # poids de chaque syllabe candidate (nil = ne peut pas porter de temps)
      def poids_temps(tokens, syls, wacc)
        poids = Array.new(syls.size)
        syls.each_index { |i| poids[i] = 0.0 if accent_bearing?(syls[i]) }
        tokens.each do |t|
          next unless t.kind == :word && t.debut && t.fin && t.fin >= t.debut && t.debut < syls.size

          candidats_du_mot(t, syls, wacc).each do |i, p|
            poids[i] = [poids[i] || -Float::INFINITY, p].max
          end
        end
        interdits(tokens, syls).each { |i| poids[i] = nil }
        poids
      end

      # syllabes qui ne portent jamais de temps : les atones d'une syllabe
      # (articles, de, à, ne…) ; un schwa hors première syllabe de mot
      # (règle 3)
      def interdits(tokens, syls)
        mots = tokens.select { |t| t.kind == :word && t.debut }
        atone = ->(t) { ATONES.include?(head_of(t).to_s.downcase) }
        out = mots.select { |t| t.fin == t.debut && atone.call(t) }.map(&:debut)
        syls.each_index do |i|
          next unless nucleus(syls[i]) == SCHWA

          out << i unless mots.any? { |t| t.debut == i && !atone.call(t) }
        end
        out
      end

      # [[indice, poids], ...] pour un mot
      def candidats_du_mot(tok, syls, wacc)
        head = head_of(tok).to_s.downcase
        fin = [tok.fin, syls.size - 1].min
        tonique = fin
        tonique -= 1 while tonique > tok.debut && !accent_bearing?(syls[tonique])
        out = []
        if NEGATIONS.include?(head) || NEGATIONS_APRES_VERBE.include?(head)
          out << [tonique, POIDS_NEGATION]
        elsif pieces(tok).all? { |p| MOTS_FONCTIONNELS.key?(p.downcase) }
          out << [tonique, POIDS_FONCTIONNEL] unless ATONES.include?(head)
        else
          out << [tonique, POIDS_ACCENT_MOT] if wacc.include?(tonique)
          out << [tonique, POIDS_VERBE] if finite_verb_head?(head)
          if tonique > tok.debut
            initiale = tok.debut
            out << [initiale, POIDS_INITIALE + (nucleus(syls[initiale]) == SCHWA ? POIDS_SCHWA : 0.0)]
          end
        end
        out.reject { |i, _| nucleus(syls[i]).empty? }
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
