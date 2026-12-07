# frozen_string_literal: true

# Syllabes : décompte (compter_syllabes, noyau_syllabique?) et découpage par
# tirets de Resultat#phones (marquer_syllabes, attaque_valide?). Voir
# docs/scansion_rules.txt, section 5 (et 2.8 h, 2.10 a pour le noyau).
module Scansion
  class << self
    # Ce cluster de consonnes est-il une attaque de syllabe française valide ?
    # consonne seule ; obstruente+liquide(+glide) ; obstruente+glide ;
    # liquide+glide ; nasale+glide ; s+obstruente seulement dans les clusters
    # de 3+ (respiration -> ʁɛs-pi..., mais abstinente -> ab-sti...)
    def attaque_valide?(chars, big = false)
      return false if chars.empty?
      return true if chars.size == 1

      ob = 'ptkbdgvfʃzʒ'
      li = 'lʁ'
      gl = 'jɥw'
      na = 'mn'
      chars.match?(/\A[#{ob}][#{li}][#{gl}]?\z/o) ||
        chars.match?(/\A[#{ob}][#{gl}]\z/o) ||
        chars.match?(/\A[#{li}][#{gl}]\z/o) ||
        chars.match?(/\A[#{na}][#{gl}]\z/o) ||
        chars.match?(/\As[#{gl}]\z/o) || # -sion -> sjɔ̃
        (big && chars.match?(/\As[#{ob}][#{li}]?[#{gl}]?\z/o))
    end

    # Insère un séparateur « - » à chaque frontière de syllabe dans une liste
    # de segments phonétiques. barriers = [index, mot_précédent, pause_précédente]
    # pour chaque début de mot. Règles :
    #  - un cluster de consonnes chevauchant une frontière de mot est coupé
    #    À la première frontière (la consonne finale du mot précédent devient
    #    coda : mer en -> mɛʁ-ɑ̃, par moi -> paʁ-mwa, l'envol est -> vɔl-ɛ...);
    #  - exception : une lettre de liaison devant un mot à initiale vocalique
    #    reste l'attaque (les amis -> lɛ-za-mi), sauf si une pause la bloque
    #    (inutiles, enfant -> til-ɑ̃), et les articles élidés l'/j' fusionnent
    #    (l'abstinente -> lab-sti...);
    #  - sinon, le tiret va devant le plus long cluster d'attaque VALIDE
    #    (per-clus -> pɛʁ-kly, re-tourne -> ʁə-tuʁn).
    # Une coda finale ne reçoit pas de séparateur ; un hiatus (pas de
    # consonne) est coupé.
    # @private
    def marquer_syllabes(phones, barriers = [], noyaux = [])
      cuts = {}
      prev_vowel = nil
      word_starts = barriers.map { |b| b[0] }
      phones.each_index do |k|
        # même règle de noyau que compter_syllabes (noyau_syllabique?) : un
        # glide y/ɥ suivi d'une voyelle du MÊME mot ne coupe pas ; devant
        # le mot suivant, c'est un hiatus (tu es -> ty-ɛ)
        next unless noyau_syllabique?(phones, k, word_starts, noyaux)

        if prev_vowel
          cut = nil
          inside = barriers.select { |b, _| b > prev_vowel && b < k }
          if inside.any? && !liaison_avant_glide?(phones, inside.first)
            cut = inside.first[0]
          elsif (info = barriers.find { |b, _| b == k })
            prev_word = info[1].to_s
            prev_paused = info[2]
            # coda du mot précédent, coupure à la frontière — sauf après le
            # pronom « y » glide (« tant y a » : j reste l'attaque, tɑ̃-tja)
            unless %w[l j].include?(prev_word) || (prev_word == 'y' && phones[k - 1] == 'j') ||
                   (!prev_paused && liaison_phone?(prev_word, phones[k - 1]))
              cut = k
            end
          end
          if cut.nil?
            cluster = phones[(prev_vowel + 1)...k].map { |p| p[0] }.join
            onset = cluster.size.downto(1).find do |len|
              attaque_valide?(cluster[-len..], cluster.size >= 3)
            end || 0
            cut = k - onset
          end
          cuts[cut] = true
        end
        prev_vowel = k
      end
      out = +''
      phones.each_with_index do |ph, k|
        out << '-' if cuts[k] && !out.empty?
        out << ph
      end
      out
    end

    # Liaison devant un mot à initiale glide (les yeux, beaux yeux) : la
    # consonne de liaison reste l'attaque, avec le glide (le-zjø, bo-zjø).
    def liaison_avant_glide?(phones, barrier)
      start, prev_word, prev_paused = barrier
      %w[j w ɥ].include?(phones[start].to_s[0]) && !prev_paused &&
        liaison_phone?(prev_word, phones[start - 1])
    end

    # Le mot se termine-t-il par une lettre de liaison, et le phone qui
    # précède la frontière est-il bien le son de cette liaison ? (« mort
    # entre » : le t est muet, le ʁ fait coda -> mɔʁ-ɑ̃)
    def liaison_phone?(prev_word, phone)
      LETTRES_LIAISON.fetch(prev_word.to_s[-1].to_s, []).include?(phone.to_s)
    end

    # Décompte des syllabes : chaque phone voyelle compte, SAUF un glide
    # rendu « y » (ɥ) directement suivi d'une voyelle — fuyait -> f-yi-jɛ fait
    # 2 syllabes, pas 3 (le y est le glide de « ui », pas un noyau)
    # barriers = débuts de mots dans phones (voir marquer_syllabes) : un glide
    # y/ɥ suivi d'une voyelle n'est un glide (non compté) que si la voyelle
    # appartient AU MÊME mot (fuyait -> f-yi-jɛ = 2) ; entre deux mots c'est
    # un hiatus et le y est le noyau /y/ compté (étendue où -> ...-dy-u = 2)
    # @private
    def compter_syllabes(phones, barriers = [], noyaux = [])
      word_starts = barriers.map { |b| b[0] }
      phones.each_index.count { |k| noyau_syllabique?(phones, k, word_starts, noyaux) }
    end

    # Le phone phones[k] est-il un noyau de syllabe ? Règle unique partagée
    # par compter_syllabes et le calcul des etendues_mots (voir compter_syllabes) :
    # une voyelle, sauf un glide y/ɥ suivi d'une voyelle du MÊME mot.
    # Après consonne + l/r (cruel, fluet, gluant), y est une voyelle : la
    # diérèse y est obligatoire (règle 2.8 h).
    # +noyaux+ : indices forcés noyaux (/y/ restauré par une diérèse).
    def noyau_syllabique?(phones, idx, word_starts, noyaux = [])
      ph = phones[idx]
      return false unless ph[0].match?(PHONEME_VOYELLE)
      return true if noyaux.include?(idx)

      nxt = phones[idx + 1]
      !(%w[y ɥ].include?(ph[0]) && nxt && nxt[0].match?(PHONEME_VOYELLE) &&
        !word_starts.include?(idx + 1) && !apres_groupe_liquide?(phones, idx, word_starts))
    end

    # (devant i + j, le glide reste : bruyant -> bʁɥi-jɑ̃ ; bruit, pluie
    # arrivent en un seul phone « yi »)
    def apres_groupe_liquide?(phones, idx, word_starts)
      idx >= 2 && %w[l ʁ].include?(phones[idx - 1]) &&
        !(phones[idx + 1][0] == 'i' && phones[idx + 2].to_s[0] == 'j') &&
        !phones[idx - 2][0].match?(PHONEME_VOYELLE) && !word_starts.include?(idx - 1)
    end
  end

  # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
  private_class_method :attaque_valide?, :liaison_avant_glide?, :liaison_phone?, :noyau_syllabique?,
                       :apres_groupe_liquide?
end
