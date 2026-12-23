# frozen_string_literal: true

#
# diction.rb — ACCENTS DE DICTION (ˌ), à l'essai (2026-12-11), sous
# interrupteur : Scansion.avec_diction { … }. Sans lui, rien ne change.
#
# Deux niveaux d'accent :
#   - l'accent de groupe (ˈ), structurel, automatique : dernière syllabe
#     non caduque du groupe (Accents.placer_accent). Seules les limites de
#     groupe se corrigent à la main ; l'accent suit son groupe. Seuls les
#     accents de groupe sont des temps : les mesures restent celles des groupes ;
#   - l'accent de diction (ˌ), plus faible, de place variable selon le
#     lecteur : à l'intérieur d'un groupe long, sur l'initiale d'un mot
#     (MA-tinée), un monosyllabe plein, un mot fonctionnel non atone
#     (« sans », « dans »), une négation ou un mot d'insistance (« très »,
#     « jamais »), en alternance avec l'accent de groupe (.x.x, .x..x, ..x..x). Il
#     ne coupe que les mesures fines (Analyse#mesures(diction: true)), que claudel
#     compte en partie (poids_diction).
#
# Placement automatique, groupe par groupe : tant qu'il reste, entre deux
# accents (le premier pouvant être celui du groupe d'avant, son e final
# compté), SEUIL_DICTION syllabes inaccentuées ou plus, dont une au moins
# dans le groupe, un accent de diction va à la meilleure candidate
# (poids, moins un coût de distance à l'accent qui suit), jamais juste
# avant ni juste après un autre accent. Une suite de trois en reçoit un
# dans un groupe sans e final après son accent (SEUIL_DICTION_SANS_E) ;
# ailleurs, seulement pour un mot d'insistance ou une négation
# (POIDS_EMPHASE et plus).
#
# Lecture imposée : « ˌ » marque un accent de diction ; un « ˈ » qui ne
# tombe pas sur l'accent de son groupe en est un aussi (lectures marquées
# avant l'essai, où ces ˈ étaient des temps). Une lecture marquée donne
# tous les accents de diction du vers : aucun n'est alors ajouté.

# Interrupteur des accents de diction (voir l'en-tête de ce fichier).
module Scansion
  # Accents de diction pendant le bloc (voir l'en-tête de diction.rb), dans
  # ce fil d'exécution, comme avec_nombres.
  def self.avec_diction(actif = true)
    avant = Thread.current[:scansion_diction]
    Thread.current[:scansion_diction] = actif ? true : false
    yield
  ensure
    Thread.current[:scansion_diction] = avant
  end

  # Vrai dans un bloc avec_diction.
  def self.diction? = Thread.current[:scansion_diction] == true

  # Couche des accents de diction de Scansion::Accents.
  module Accents
    # suite inaccentuée (dans un groupe) qui reçoit un accent de diction
    SEUIL_DICTION = 4
    # même chose dans un groupe sans e final après son accent : une suite
    # de trois y suffit (« ta-ˌta-ta-ˈta »). Tiré des lots lus avec les ˌ
    # (2026-12-12) : le lecteur coupe 65 % des groupes de 4 sans e final,
    # 1 sur 32 avec un e final.
    SEUIL_DICTION_SANS_E = 3
    # poids des candidates
    POIDS_DICTION_INITIALE = 2.0 # première syllabe d'un mot plein (ou monosyllabe)
    POIDS_DICTION_LONG = 0.5     # s'ajoute pour un mot de trois syllabes ou plus
    POIDS_EMPHASE = 3.0          # négation, mot d'insistance
    POIDS_DICTION_FONCTIONNEL = 2.0 # mot fonctionnel entier (« sans », « dans », « nous »)
    POIDS_DICTION_FINALE = 1.0 # dernière syllabe accentuable d'un mot plein de deux syllabes ou plus
    # Début de vers (2026-12-21, lots lus avec les ˌ) : aucun accent avant la
    # 1re syllabe, qui n'est donc pas écartée comme celle qui suit un accent ;
    # le lecteur met pourtant son ˌ sur la 2e bien plus souvent (« kaʁ-ˌla-pɛʁ-ˈsɔn »,
    # « lɔʁ-ˌskə-ʒə-ˈfy »), sur la 1re surtout pour un monosyllabe ou un mot
    # d'insistance (« ˌtut-le-ˈplɑ̃t », « ˌnɔ̃-paʁ… »). La 1re perd donc
    # DECOTE_PREMIERE, la 2e est candidate d'office avec POIDS_DEUXIEME.
    DECOTE_PREMIERE = 2.0
    POIDS_DEUXIEME = 1.0
    # mots d'insistance (en plus des négations)
    EMPHASE = (ADVERBES_ATTACHES - %w[non ô bien] +
               %w[tant tellement toujours tout toute tous toutes jamais rien]).freeze
    # coût de la distance d'un accent de diction à l'accent qui le suit :
    # trois syllabes plutôt que deux (.x..x)
    COUT_DISTANCE_DICTION = { 2 => 0.5, 3 => 0.0, 4 => 0.5 }.freeze

    class << self
      private

      # Accents de diction d'un vers : ceux de sa lecture imposée (« ˌ », et
      # « ˈ » hors de l'accent de son groupe) s'il en a une, sinon ceux que
      # place accents_diction.
      def diction_de(tokens, syls, groups, marques)
        return accents_diction(tokens, syls, groups) unless marques

        de_groupe = groups.filter_map(&:accent)
        ((marques[:diction].to_a + marques[:accents]) - de_groupe).select { |i| i < syls.size }.uniq.sort
      end

      # Indices des syllabes portant un accent de diction.
      # @param groups [Array<Groupe>] groupes, accents placés
      # @return [Array<Integer>]
      def accents_diction(tokens, syls, groups)
        poids = debut_de_vers(poids_diction(tokens, syls))
        fixes = groups.filter_map(&:accent).uniq
        choisis = []
        groups.each do |g|
          a = g.accent
          lo = g.debut
          next unless a && lo && lo < a

          loop do
            pris = (fixes + choisis).sort
            choix = diction_du_groupe(lo, a, pris, poids, seuil_du_groupe(g, a))
            break unless choix

            choisis << choix
          end
        end
        choisis.sort
      end

      # Poids du début de vers (voir DECOTE_PREMIERE) : seul le premier groupe
      # s'en sert (ailleurs, la 2e syllabe suit l'accent d'un groupe d'une
      # syllabe et reste écartée).
      def debut_de_vers(poids)
        poids = poids.dup
        poids[0] -= DECOTE_PREMIERE if poids[0]
        poids[1] = [poids[1] || -Float::INFINITY, POIDS_DEUXIEME].max if poids.size > 1
        poids
      end

      # Une candidate pour la première suite assez longue sans accent qui
      # finit dans le groupe [+debut+, +accent+], ou nil. La suite se compte
      # depuis l'accent précédent, e final du groupe d'avant compris ; la
      # candidate reste dans le groupe.
      def diction_du_groupe(debut, accent, pris, poids, seuil = SEUIL_DICTION)
        avant = pris.select { |i| i < debut }.max || -1
        bornes = ([avant] + pris.select { |i| i.between?(debut, accent) }).sort.uniq
        bornes.each_cons(2) do |gauche, droite|
          longueur = droite - gauche - 1
          next if longueur < SEUIL_DICTION - 1

          candidates = ([gauche + 1, debut].max..(droite - 2)).reject do |i|
            poids[i].nil? || pris.include?(i - 1) || pris.include?(i + 1)
          end
          candidates = candidates.select { |i| poids[i] >= POIDS_EMPHASE } if longueur < seuil
          milieu = (gauche + droite) / 2.0
          choix = candidates.max_by { |i| [poids[i] - cout_distance_diction(droite - i), -(i - milieu).abs, -i] }
          return choix if choix
        end
        nil
      end

      # SEUIL_DICTION_SANS_E si l'accent finit le groupe (pas d'e final après lui)
      def seuil_du_groupe(group, accent)
        group.fin == accent && accent - group.debut >= 3 ? SEUIL_DICTION_SANS_E : SEUIL_DICTION
      end

      def cout_distance_diction(n) = COUT_DISTANCE_DICTION.fetch(n) { 0.5 * (n - 3) }

      # poids de chaque syllabe candidate (nil = pas d'accent de diction) ;
      # un proclitique (« sans », « suis » devant leur tête) peut en porter un,
      # à la différence des temps (temps.rb)
      def poids_diction(tokens, syls)
        poids = Array.new(syls.size)
        tokens.each do |t|
          next unless t.nature == :mot && t.debut && t.fin && t.fin >= t.debut && t.debut < syls.size

          candidates_diction(t, syls).each do |i, p|
            poids[i] = [poids[i] || -Float::INFINITY, p].max
          end
        end
        interdits(tokens, syls).each { |i| poids[i] = nil if i < poids.size }
        poids
      end

      # [[indice, poids], …] des syllabes d'un mot qui peuvent porter un
      # accent de diction
      def candidates_diction(tok, syls)
        head = tete_de(tok).to_s.downcase
        fin = [tok.fin, syls.size - 1].min
        tonique = fin
        tonique -= 1 while tonique > tok.debut && !porte_accent?(syls[tonique])
        return [[tonique, POIDS_EMPHASE]] if negation?(tok) || EMPHASE.include?(head)

        if fonctionnel_entier?(tok)
          # « au-dessus » : sa tête « au » est atone, pas sa finale
          return [] if (ATONES.include?(head) && tonique == tok.debut) || noyau(syls[tonique]).empty?

          return [[tonique, POIDS_DICTION_FONCTIONNEL]]
        end
        i = tok.debut
        return [] if noyau(syls[i]).empty?

        p = POIDS_DICTION_INITIALE
        p += POIDS_SCHWA if noyau(syls[i]) == SCHWA
        p += POIDS_DICTION_LONG if (tok.debut..fin).count { |k| porte_accent?(syls[k]) } >= 3
        out = [[i, p]]
        out << [tonique, POIDS_DICTION_FINALE] if tonique > i && porte_accent?(syls[tonique])
        out
      end
    end
  end
end
