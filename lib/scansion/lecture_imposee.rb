# frozen_string_literal: true

# Lecture imposée (transcription corrigée à la main) : ses marques d'accent et
# de groupe, et les mots de la lecture calculée reportés sur ses syllabes. Les
# syllabes elles-mêmes : Scansion.resultat_impose.
module Scansion
  class << self
    # Reporte les étendues des mots de la lecture calculée (+calcule+) sur les
    # syllabes d'une lecture imposée qui en diffère (+impose+, sans
    # étendues). Une correction change d'ordinaire peu de chose (un e retiré,
    # une diérèse) : les deux suites de phones sont alignées (distance
    # d'édition), et chaque syllabe imposée va au mot qui possède le plus de
    # ses phones ; une syllabe toute neuve, au mot de la syllabe d'avant.
    # Sans cela, les mots étaient retrouvés par l'IPA de chacun, prononcé
    # seul : « m'absenter » (/mabsɑ̃te/) ne retrouvait pas « teʁ » (liaison),
    # et la répartition proportionnelle de repli décalait tous les mots, puis
    # les coupes de groupe.
    # @param impose [Resultat] lecture imposée (Scansion.resultat_impose)
    # @param calcule [Resultat] lecture calculée du même vers
    # @return [Resultat] +impose+ avec ses étendues de mots, ou +impose+ tel
    #   quel si le report échoue (les mots sont alors alignés par l'IPA)
    # @private
    def transposer_etendues(impose, calcule)
      spans = calcule.etendues_mots
      return impose unless calcule.aligne && spans

      owners = proprietaires_imposes(calcule.phones.split('-'), impose.phones.split('-'), spans)
      return impose unless owners&.each_cons(2)&.all? { |a, b| a <= b }

      impose.dup.tap { |r| r.etendues_mots = etendues_reportees(spans, owners) }
    end

    # Marques d'une lecture IMPOSÉE : « ˈ » sur une syllabe l'accentue,
    # « | » (ou « / ») ferme un groupe rythmique après la syllabe qui précède.
    # Les syllabes sont comptées comme dans #resultat_impose.
    # Ex. « mɔ̃-nɑ̃-ˈfɑ̃ |-ma-ˈsœʁ » -> { accents: [2, 4], coupes: [2] }.
    # @param phones [String] la lecture
    # @return [Hash, nil] { accents: [indices], coupes: [indices] }, ou nil si
    #   la lecture ne porte aucune marque (groupes et accents sont alors
    #   calculés). Dès qu'il y a une marque, les « | » décrivent tous les
    #   groupes : sans « | », le vers est un seul groupe.
    # @private
    def marques_lecture(phones)
      accents = []
      coupes = []
      n = 0
      phones.to_s.gsub(%r{\s*[|/]\s*}, '-|-').split('-').each do |morceau|
        if morceau == '|'
          coupes << n - 1 if n.positive?
          next
        end
        syllabe = morceau.gsub(/[ˈˌ'\s]/, '')
        next if syllabe.empty?

        accents << n if morceau.include?('ˈ')
        n += 1
      end
      coupes = coupes.uniq.reject { |c| c >= n - 1 }
      return nil if accents.empty? && coupes.empty?

      { accents: accents, coupes: coupes }
    end

    private

    # Pour chaque syllabe imposée, l'indice de l'étendue (du mot) qui la porte.
    # @return [Array<Integer>, nil] nil si aucune syllabe n'a de mot
    def proprietaires_imposes(anciennes, nouvelles, spans)
      owner = {}
      spans.each_with_index { |sp, k| (sp[:debut]..sp[:fin]).each { |s| owner[s] = k } }
      avant = unites_syllabes(anciennes)
      apres = unites_syllabes(nouvelles)
      votes = Array.new(nouvelles.size) { Hash.new(0) }
      apparier_unites(avant.map(&:first), apres.map(&:first)).each do |i, j|
        k = owner[avant[i][1]]
        votes[apres[j][1]][k] += 1 if k
      end
      completer(votes.map { |v| v.max_by { |k, n| [n, -k] }&.first })
    end

    # Une syllabe sans phone apparié prend le mot de la syllabe d'avant (ou
    # d'après, en tête de vers).
    def completer(owners)
      return nil if owners.compact.empty?

      precedent = owners.compact.first
      owners.map { |k| precedent = k || precedent }
    end

    # Phones (graphèmes : « ɑ̃ » est un) avec l'indice de leur syllabe.
    def unites_syllabes(syllabes)
      syllabes.each_with_index.flat_map { |syl, i| syl.scan(/\X/).map { |u| [u, i] } }
    end

    # Paires [i, j] de phones appariés (identiques ou substitués) par la
    # distance d'édition entre +avant+ et +apres+.
    def apparier_unites(avant, apres)
      dist = Array.new(avant.size + 1) { |i| Array.new(apres.size + 1, 0).tap { |ligne| ligne[0] = i } }
      dist[0] = (0..apres.size).to_a
      (1..avant.size).each do |i|
        (1..apres.size).each do |j|
          diagonale = dist[i - 1][j - 1] + cout(avant[i - 1], apres[j - 1])
          dist[i][j] = [dist[i - 1][j] + 1, dist[i][j - 1] + 1, diagonale].min
        end
      end
      remonter(dist, avant, apres)
    end

    def cout(une, autre) = une == autre ? 0 : 1

    def remonter(dist, avant, apres)
      i = avant.size
      j = apres.size
      paires = []
      while i.positive? && j.positive?
        if dist[i][j] == dist[i - 1][j - 1] + cout(avant[i - 1], apres[j - 1])
          paires << [i -= 1, j -= 1]
        elsif dist[i][j] == dist[i - 1][j] + 1
          i -= 1
        else
          j -= 1
        end
      end
      paires.reverse
    end

    # Étendues des mots sur les syllabes imposées ; un mot sans syllabe (« m' »
    # élidé, ou mot dont toutes les syllabes ont disparu) garde une étendue
    # vide (fin = début − 1) à sa place.
    def etendues_reportees(spans, owners)
      spans.each_with_index.map do |sp, k|
        idx = owners.each_index.select { |s| owners[s] == k }
        next sp.merge(debut: idx.first, fin: idx.last) unless idx.empty?

        pos = owners.index { |o| o > k } || owners.size
        sp.merge(debut: pos, fin: pos - 1)
      end
    end
  end
end
