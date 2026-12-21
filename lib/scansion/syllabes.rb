# frozen_string_literal: true

# Syllabes : décompte (compter_syllabes, noyau_syllabique?) et découpage par
# tirets de Resultat#phones (marquer_syllabes, attaque_valide?,
# geminer_prefixe_in, oter_r_restaure, lier_mots_en_ant, forcer_liaisons). Voir
# docs/scansion_rules.txt, section 5 (et 2.8 h, 2.10 a pour le noyau ; 1.13 pour les liaisons).
module Scansion
  # Déterminants du nom masculin singulier qui ne sont jamais pronoms devant
  # un verbe : le mot en -er qui les suit est un nom (voir oter_r_restaure).
  DETERMINANTS_DU_NOM = %w[un du au ce cet mon ton son notre votre quel chaque quelque aucun nul].freeze
  # Adjectifs en -er au r muet qui se placent avant le nom : après un
  # déterminant, ils ne sont pas pris pour un nom (voir oter_r_restaure).
  # Les quatre que portent presque tous les cas relevés.
  ADJECTIFS_EN_ER = %w[léger entier singulier princier].freeze
  # Adverbes et prépositions en -ant : leur liaison reste celle d'espeak-ng
  # (voir lier_mots_en_ant).
  SANS_LIAISON_EN_ANT = %w[maintenant pendant avant devant durant pourtant cependant autant tant quant
                           auparavant dorénavant].freeze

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

    # Préfixe in- devant la même consonne (règle 5, géminée de diction) : la
    # consonne double d'un mot en inn-, imm-, ill-, irr- lu i + consonne se
    # dit double en diction soignée ; elle ferme la première syllabe et ouvre
    # la suivante (l'illusion -> lil-ly-zjɔ̃, immense -> im-mɑ̃s), sans
    # syllabe de plus. La seconde lettre, muette pour l'aligneur, reçoit le
    # second phone. Rien ne change si espeak lit une voyelle nasale
    # (ɛ̃-mɑ̃-ʒabl) ou si la seconde lettre est déjà prise. Règle provisoire,
    # tirée des lectures marquées des tomes 3 et 4. Modifie words_out en place.
    PREFIXE_IN_DOUBLE = { 'nn' => 'n', 'mm' => 'm', 'll' => 'l', 'rr' => 'ʁ' }.freeze

    def geminer_prefixe_in(words_out)
      words_out.each do |w|
        consonne = PREFIXE_IN_DOUBLE[w[:word].downcase[/\Ai(nn|mm|ll|rr)/, 1]]
        next unless consonne

        pairs = w[:pairs]
        tags = w[:tags]
        next unless pairs.size >= 3 && pairs[0] == ['i', false] && pairs[1] == [consonne, false] &&
                    tags[1] == [1, 2] && tags[2..].none? { |from, _| from < 3 }

        pairs.insert(2, [consonne, false])
        tags.insert(2, [2, 3])
      end
    end

    # Liaison imposée ou ôtée mot à mot (options mots_lies, mots_delies) :
    # la liaison d'espeak-ng est le dernier phone du mot (consonne_liaison_*),
    # que la syllabation porte ensuite au mot suivant. Seulement devant un
    # mot à initiale vocalique, h muet ou y-glide, sans pause entre les deux,
    # et pour une lettre finale de LETTRES_LIAISON, avec son premier son (pas
    # m ; ni r ou p, absentes de la table : la syllabation les laisserait en
    # coda, voir liaison_phone?). mots_lies : le son s'ajoute si le mot finit
    # par une voyelle (« fumant une » -> fy-mɑ̃-tyn) ; mots_delies : il s'ôte
    # s'il suit une voyelle (« les amis » -> le-a-mi) ; un mot qui finit par
    # un son consonne garde sa lecture (avec, chantent). Pour l'étude des
    # liaisons du laboratoire ; aucun régime ne s'en sert. Modifie words_out
    # en place.
    def forcer_liaisons(words_out, words, paused, opts)
      lies = opts[:mots_lies]&.map(&:downcase)
      delies = opts[:mots_delies]&.map(&:downcase)
      return unless lies || delies

      words_out.each_with_index do |w, k|
        mot = words[k].downcase
        son = son_de_liaison(mot, words[k + 1], paused[k])
        paires = w[:pairs]
        next if son.nil? || paires.empty?

        dernier = paires.last.first
        if delies&.include?(mot) && dernier == son && paires.size > 1 && paires[-2].first.match?(PHONEME_VOYELLE)
          [paires, w[:tags]].each(&:pop)
        elsif lies&.include?(mot) && dernier.match?(PHONEME_VOYELLE)
          paires << [son, false]
          w[:tags] << [w[:word].size - 1, w[:word].size] # la consonne finale écrite
        end
      end
    end

    # Le r final qu'espeak-ng ne dit pas, restauré devant une voyelle
    # (consonne_liaison_r), est celui d'un infinitif en -er : « aller à la
    # chasse » -> a-leʁ-a. L'aligneur, qui lit mot à mot, le rend à tout mot
    # en -r. Il est ôté ici :
    # - devant une pause graphique, qui bloque toute liaison (« de retourner
    #   travailler, alors » -> tʁa-va-je-a-lɔʁ) ;
    # - après un déterminant qui n'est jamais pronom (DETERMINANTS_DU_NOM) :
    #   le mot est alors un nom (« un cerisier en fleur » -> sə-ʁi-zje-ɑ̃,
    #   « son passager allait »). Pas après le, la, l', les, leur, pronoms
    #   devant un infinitif (« le quitter enfin »).
    #   Sauf les adjectifs de ADJECTIFS_EN_ER, qui gardent leur r devant leur
    #   nom (« un léger ennui » -> le-ʒeʁ-ɑ̃-nyi, « un singulier effet » ;
    #   premier, dernier sont liés par espeak-ng et ne passent pas par ici).
    # Limites : un nom sans déterminant devant lui, ou après le, l', garde son
    # r ; un adjectif hors de la liste le perd après un déterminant (« un
    # grossier animal »). Le compte de syllabes ne change pas. Modifie
    # words_out en place.
    def oter_r_restaure(words_out, words, paused)
      words_out.each_with_index do |w, k|
        paires = w[:pairs]
        mot = words[k].downcase
        next unless paires.size > 1 && paires.last == ['ʁ', true] && mot.end_with?('r')

        nom = k.positive? && !ADJECTIFS_EN_ER.include?(mot) && DETERMINANTS_DU_NOM.include?(words[k - 1].downcase)
        next unless paused[k] || nom

        w[:tags].pop if w[:tags].size == paires.size
        paires.pop
      end
    end

    # Liaison en t après un mot en -ant (participe ou adjectif) devant une
    # initiale vocalique, un h muet ou un y-glide, sans pause : « en fumant
    # une cigarette » -> ɑ̃-fy-mɑ̃-tyn, « ayant étudié », « éblouissant et
    # frêle ». espeak-ng la fait rarement ; le lecteur des lectures corrigées
    # la fait (26 sites sur 30 d'une feuille de 2026-12-21). Pas :
    # - en registre parlé (opts[:parle]) ;
    # - après un déterminant (DETERMINANTS_DU_NOM, le, l') : le mot est un
    #   nom, qui ne se lie jamais (« un enfant à nourrir », « l'instant où »).
    #   Après « en », le ou l' est un pronom (« en le voyant arriver ») ;
    # - pour les adverbes et prépositions de SANS_LIAISON_EN_ANT, laissés à
    #   la lecture d'espeak-ng (« tant aimé », « quant à » liés ;
    #   « maintenant il », « pendant un » non).
    # Limites : un nom sans déterminant devant lui est lié (« sans carburant
    # ou ») ; un participe après le, l' pronom sans « en » ne l'est pas
    # (« l'encourageant au contraire »). Le compte de syllabes ne change pas.
    # Modifie words_out en place.
    def lier_mots_en_ant(words_out, words, paused, opts)
      return if opts[:parle]

      words_out.each_with_index do |w, k|
        mot = words[k].downcase
        paires = w[:pairs]
        next unless mot.end_with?('ant') && !SANS_LIAISON_EN_ANT.include?(mot) && !nom_en_ant?(words, k)
        next unless paires.any? && paires.last.first.match?(PHONEME_VOYELLE) &&
                    son_de_liaison(mot, words[k + 1], paused[k]) == 't'

        paires << ['t', false]
        w[:tags] << [w[:word].size - 1, w[:word].size] # le t final écrit
      end
    end

    # Le mot en -ant d'indice +indice+ suit-il un déterminant (c'est alors un nom) ?
    def nom_en_ant?(words, indice)
      return false unless indice.positive?

      avant = words[indice - 1].downcase
      DETERMINANTS_DU_NOM.include?(avant) ||
        (%w[le l].include?(avant) && !(indice > 1 && words[indice - 2].casecmp?('en')))
    end

    # Son de liaison de +mot+ devant +suivant+ (forcer_liaisons), ou nil.
    def son_de_liaison(mot, suivant, pause)
      return if suivant.nil? || pause || !liaison_initiale?(suivant) || h_aspiré?(suivant.downcase) ||
                mot.end_with?('m')

      LETTRES_LIAISON[mot[-1]]&.first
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
                       :apres_groupe_liquide?, :geminer_prefixe_in, :forcer_liaisons, :son_de_liaison,
                       :oter_r_restaure, :lier_mots_en_ant, :nom_en_ant?
end
