# frozen_string_literal: true

# Appel d'espeak-ng (Scansion.espeak) et préparation du texte : normalisation commune avec mots_de
# (entités, balises, nombres, titres en chiffres romains), réécritures pour
# espeak seulement (t euphonique, « qu' » familier, aujourd'hui) et relecture
# des mots en « th » qu'espeak-ng lit à l'anglaise.
module Scansion
  # Complète un mot composé dans masque (voir mots_composes) : COMBINING
  # GRAPHEME JOINER, compté dans \p{Word} (le mot reste d'un tenant), sans son.
  JOINT_INVISIBLE = "\u034F"

  class << self
    # Phonétise, en essayant dans l'ordre : le backend FFI en processus
    # (gem phonemizer_ffi, appelle libespeak-ng directement — pas de
    # fork/exec par mot, sortie identique octet par octet au gem, voir
    # spec/syllabification_spec.rb), puis l'API du gem phonemizer (son nom de
    # require), puis le CLI `phonemize` qu'il fournit, puis espeak-ng directement.
    # Chaque stratégie renvoie nil en cas d'échec (LoadError compris), sauf le
    # dernier recours qui laisse l'erreur d'espeak-ng se propager.
    # +frontieres+ : garder les espaces d'espeak entre les mots, en FRONTIERE
    # (voir segments_repli) ; sinon la sortie est d'un seul tenant.
    def espeak(line, frontieres: false)
      line = entree_espeak(normaliser_entree(line))
      raw = espeak_brut(line)
      # espeak-ng lit à l'anglaise certains mots (Mithridate -> mɪθɹɪdeɪt,
      # éther -> eɪðə, d'aujourd'hui -> dɔːdʒədhjuːi, qu'hier -> kwhiə), que
      # l'aligneur ne peut pas suivre : on relit alors le vers réécrit pour
      # espeak seulement (voir relectures), si cela réduit les bascules.
      if changements_de_langue(raw).positive?
        lu = line
        relectures(line).each do |respelled|
          raw2 = espeak_brut(respelled)
          next unless changements_de_langue(raw2) < changements_de_langue(raw)

          raw = raw2
          lu = respelled
          break if changements_de_langue(raw).zero?
        end
        raw = relire_au_singulier(lu, raw)
      end
      nettoyer_ipa(raw.to_s, frontieres: frontieres)
    end

    # @private
    def espeak_brut(line)
      raw = phonemizer_ffi(line)
      raw = phonemizer_gem(line) if raw.nil?
      raw = phonetiser_cli_protege(line) if raw.nil?
      raw = espeak_ng(line) if raw.nil?
      raw
    end

    # Normalise la ligne d'entrée pour mots_de ET espeak, afin que lettres et
    # phones restent cohérents : entités HTML (&nbsp; etc.) et chiffres,
    # écrits en lettres (règle 2.1 f) ou masqués (espeak lirait « 31 »,
    # mots_de ne garde que les lettres).
    # Idempotent : scander_ligne normalise une fois et passe la ligne nettoyée en
    # aval ; espeak normalise à nouveau seulement pour rester sûr comme point
    # d'entrée autonome.
    def normaliser_entree(line)
      line = lettres_ordinaires(line).unicode_normalize(:nfc)
      return ' ' if titre_romain?(line)

      lu = line.dup
      Nombres.occurrences(line).reverse_each { |debut, fin, mots| lu[debut..fin] = " #{mots} " }
      lu.gsub(MASQUE_NORMALISATION, ' ')
    end

    # Mots d'un vers avec la position de leur 1re lettre dans +line+, dans
    # l'ordre de mots_de(normaliser_entree(line)) : [[mot, position], …]. Les
    # mots d'un nombre lu en lettres (Nombres) portent [début, fin] des
    # chiffres au lieu d'une position.
    # @private
    def mots_et_positions(line)
      mots = []
      masque(line).downcase.gsub(/['’-]/, ' ').scan(/[a-zà-ÿœ]+/u) { |m| mots << [m, Regexp.last_match.begin(0)] }
      Nombres.occurrences(line).each do |debut, fin, lettres|
        mots_de(lettres).each { |m| mots << [m, [debut, fin]] }
      end
      mots.each_with_index.sort_by { |(_, pos), i| [pos.is_a?(Array) ? pos[0] : pos, i] }.map(&:first)
    end

    # Ce que normaliser_entree retire, masqué par AUTANT d'espaces : mêmes
    # mots, positions du texte d'origine (Accents.tokeniser, Graphies).
    # @private
    def masque(line)
      line = mots_composes(lettres_ordinaires(line))
      return ' ' * line.length if titre_romain?(line)

      masque = line.gsub(MASQUE_NORMALISATION) { |m| ' ' * m.length }
      # un nombre lu couvre aussi des lettres et signes (1h23, 1,5, 600 000) :
      # tout son empan est masqué, comme normaliser_entree le remplace
      Nombres.occurrences(line).each { |debut, fin, _| masque[debut..fin] = ' ' * (fin - debut + 1) }
      masque
    end

    # Lettres de style (alphabets « mathématiques » 𝘊’𝘦𝘴𝘵, 𝐠𝐫𝐚𝐬, lettres pleine
    # chasse ｍｏｔ, et les quelques symboles de lettres que ces alphabets
    # empruntent, ℎ ℯ ℴ) : des sites et réseaux sociaux s'en servent pour
    # simuler l'italique ou le gras, et espeak-ng ne les lit pas comme des
    # lettres. Chacune est remplacée par sa lettre ordinaire (compatibilité
    # Unicode, NFKC), UN caractère pour UN : les positions du texte d'origine
    # restent valables (masque, Graphies, tokens).
    STYLES_DE_LETTRES = /[\u{1D400}-\u{1D7FF}\u{FF01}-\u{FF5E}\u{2100}-\u{214F}]/

    # Traits d'union typographiques (U+2010, et U+2011 l'insécable, que posent
    # les traitements de texte) : lus comme le trait d'union du clavier, UN
    # caractère pour UN. Sans cela « dit‑il » était deux mots sans liaison, et
    # le vers ne s'alignait pas.
    TRAITS_D_UNION = "\u2010\u2011"

    # @private
    def lettres_ordinaires(line)
      line = line.tr(TRAITS_D_UNION, '-') if line.match?(/[#{TRAITS_D_UNION}]/o)
      return line unless line.match?(STYLES_DE_LETTRES)

      line.gsub(STYLES_DE_LETTRES) do |c|
        ordinaire = c.unicode_normalize(:nfkc)
        ordinaire.length == 1 ? ordinaire : c
      end
    end

    # Accents tapés comme diacritiques séparés (« e » + U+0302, texte venu
    # d'un Mac ou du web) : espeak-ng ne les lit pas (« me\u0302me » -> məm).
    # normaliser_entree compose tout (NFC). Pour les positions, masque compose
    # chaque mot et le complète en fin de mot par autant de JOINT_INVISIBLE
    # qu'il a perdu de caractères : début et fin de mot restent ceux du texte
    # d'origine (Graphies.positions_lettres replace les lettres du milieu).
    def mots_composes(line)
      return line unless line.match?(/\p{M}/)

      line.gsub(/[\p{L}\p{M}]+/) do |mot|
        compose = mot.unicode_normalize(:nfc)
        compose + (JOINT_INVISIBLE * (mot.length - compose.length))
      end
    end

    # Ligne réduite à un numéro de section en chiffres romains (II, IV.) :
    # un titre, sans syllabe (espeak-ng lirait « II » « deux romain »).
    # @private
    def titre_romain?(line)
      line.gsub(MASQUE_NORMALISATION, '').match?(/\A\s*[IVXLC]+\.?\s*\z/)
    end

    # Réécritures pour espeak-ng SEULEMENT (les mots du vers, eux, ne changent
    # pas) :
    # - t euphonique (a-t-il, va-t-elle) : phonemizer_ffi transcrit chaque
    #   morceau entre tirets à part, et un « t » isolé se lit alors « té »
    #   (ka-te-il) ; il est collé au pronom : a til ;
    # - « qu' » familier devant une consonne (qu'ça, qu'les) : seul,
    #   phonemizer le lit « kw » ; suivi d'une espace, « k » ;
    # - « -écus » (vécus, survécus, écus) : espeak-ng prononce le s (vekys),
    #   comme dans focus ou blocus ; réécrit « -écues » (veky, liaison z
    #   devant voyelle comme tout pluriel). Règle lexicale d'exception : les
    #   autres participes en -cus/-çus (vaincus, reçus, déçus…) sont déjà lus
    #   sans s ;
    # - « -sied(s) » (sied, assied, rassied, messied : seoir, asseoir) :
    #   espeak-ng lit « sid » ; réécrit « -sié(s) » (sje). Même statut.
    # Noms anglais lus à la française, selon les lectures corrigées (lot 3) :
    # Peter -> pi-tɛʁ, LinkedIn -> lin-kə-din (le ə vient de l'aligneur,
    # e interne compté, 1.1). Règle lexicale d'exception (2.1 e).
    # « ouï » (ouïe, ouïr, inouï, chouïa, éblouï) : le tréma marque le hiatus,
    # mais espeak-ng lit wi ou wj (inouï -> inwj) ; réécrit « ouhi » (u-i).
    # De même « aï », « oï » en fin de mot (haï, haïe, Sinaï, Mastaï) ou devant
    # « -le(s) » (zoïle) : espeak-ng lit le ï glide (aj, zɔjl) ; réécrit « ahi »,
    # « ohi » (a-i, zo-il). Ailleurs il le lit déjà voyelle (naïf, Moïse).
    # « -y » pronom après un trait d'union en fin de mot (songez-y,
    # allons-y.) : seul, espeak-ng lit la lettre (« i grec ») ; réécrit « -i »,
    # « -zi » après s, x, z (liaison : songez-y -> sɔ̃-ʒe-zi ; phonemizer_ffi
    # lit chaque morceau entre tirets à part, sans liaison).
    # - trait d'union devant une voyelle ou un h (peut-être, c'est-à-dire,
    #   bien-aimé, États-Unis, fais-en) : phonemizer_ffi lisant chaque morceau
    #   à part, la liaison manquait (pø-ɛtʁ). Le trait d'union devient une
    #   espace : le composé se lit comme ses mots séparés (pø-tɛtʁ), liaison
    #   comprise, et sans elle là où espeak-ng n'en fait pas entre deux mots
    #   (là-haut, pot-au-feu). Pas après un nom en -s, -x ou -z (arcs-en-ciel,
    #   porcs-épics, Jules-Antoine) : la liaison ne passe qu'après un mot
    #   liant (quelques-uns, beaux-arts), voir sans_liaison_en_compose?.
    # - « de son » devant une voyelle ou un h (de son âme, de son ivresse) :
    #   après « de », espeak-ng lit « son » comme le nom, sans liaison
    #   (də-sɔ̃-am) ; une virgule après « de », pour lui seul, les fait lire à
    #   part (sɔ̃-nam, comme « à son âme »). Les pauses du vers se lisent sur
    #   le vers, pas sur ce texte. Limite : le nom lui-même (« un bruit de
    #   son aigu »), rare. Règle lexicale d'exception (2.1 e).
    ANGLAIS = { 'peter' => 'Pitère', 'linkedin' => 'Linnkedine' }.freeze
    ANGLAIS_LEXICAL = /\b(?:#{ANGLAIS.keys.join('|')})\b/i
    # Noms bibliques en hiatus o-a / o-o (Joad, Moab, Booz : deux syllabes) :
    # espeak-ng les lit à l'anglaise (dʒəʊd, məʊab, buːz), une syllabe de
    # moins. Leur premier o s'écrit ô (Jôad -> ʒoad, Bôoz -> boɔz). Un motif
    # « oa + consonne finale » prendrait aussi road, load, coat, lus à
    # l'anglaise à bon droit : règle lexicale d'exception (2.1 e).
    HIATUS_BIBLIQUES = /\b(?:joad|joab|moab|boaz|booz)s?\b/i
    # Aaron : deux syllabes (a-ʁɔ̃, chez Racine comme dans l’usage) ;
    # espeak-ng lit les deux a (a-a-ʁɔ̃). Réécrit « Aron » (2.1 e).
    AARON = /\b(a)a(rons?)\b/i
    # s + h muet lu z, à la jointure d’un composé (gentils|hommes, Males|herbes,
    # trans|humance) : espeak-ng y lit « sh » ʃ (ʒɑ̃tilʃɔm, malɛʃɛʁb,
    # tʁɑ̃ʃymɑ̃s). « sh » s’écrit z, le l de gentils tombe (gentizommes ->
    # ʒɑ̃tizɔm, Malezerbes -> malzɛʁb) ; l’aligneur lit les lettres d’origine
    # (règle 2.3 a). Lexical : ailleurs « sh » est ʃ (shako, Ashod), et
    # déshonneur, déshabiller, bonshommes sont déjà lus z (2.1 e).
    S_H_LU_Z = /\b(?:(genti)ls|(males)|(tran)s)h(?=ommes?\b|erbes?\b|um)/i
    # Trait d'union entre une lettre et une voyelle ou un h : lu comme une
    # espace (voir entree_espeak), après les réécritures du t euphonique et
    # du pronom -y, qui gardent le leur devant une consonne.
    TRAIT_UNION_AVANT_VOYELLE = /(?<=[[:alpha:]])-(?=[aeiouyhàâäéèêëîïôöùûüœ])/i
    # Même mot de part et d'autre de « à » ou « en » (vis-à-vis, pas-à-pas,
    # deux-à-deux) : les deux traits d'union sont lus comme des espaces, la
    # locution entière allant à espeak-ng (vi-za-vi, pa-za-pa ; voir
    # mot_repete_lu).
    MOT_REPETE_EN_COMPOSE = /\b([[:alpha:]]+)-(à|en)-(\1)\b/i
    # Mots liants en composé absents des listes de la couche accents
    # (adverbes, pronoms, « bas », « tiers ») : voir mot_liant?. « mieux-être »,
    # « pis-aller » se lient.
    MOTS_LIANTS_EN_PLUS = %w[très plus moins mieux pis pas nous vous ils elles bas basse basses tiers].freeze
    # « de » devant « son » + voyelle ou h (voir entree_espeak).
    DE_SON_AVANT_VOYELLE = /\b(de)(?=\s+son\s+[aeiouyhàâäéèêëîïôöùûüœ])/i
    # « amer(s) » : espeak-ng le lit sans r, comme un infinitif (ame). Il
    # s'écrit « amère(s) » pour lui seul (a-mɛʁ ; pluriel lié comme tout
    # pluriel : amers et -> a-mɛʁ-ze). Règle lexicale d'exception (2.1 e).
    AMER = /\bamers?\b/i
    # « tous » dont le s ne se dit pas (tou deux, trois, quatre, tou ceux, de
    # tou côtés) : espeak-ng y dit le s du pronom (tus-dø). Il s'écrit « tou »
    # pour lui seul. Devant un nom sans article, une liste : le pronom, dont
    # le s se dit, précède aussi des noms et des adverbes (« soyons tous
    # frères », « tous vers le ciel »), et ces mots-là n'y sont pas. Règle
    # lexicale d'exception (2.1 e).
    NOMS_APRES_TOUS = %w[côtés cotés costés costez propos moments coups points temps pays cas
                         vents maux biens moyens climats chemins métiers soins bords rivages degrés
                         charmes plaisirs secours vêtements liens bruits regards].freeze
    TOUS_S_MUET = /\b(tou)s(?=\s+(?:deux|trois|quatre|ceux|#{NOMS_APRES_TOUS.join('|')})\b)/i
    # « tous autres » : espeak-ng y lie le s du pronom (tu-sotʁ) ; écrit
    # « toux », il se lie en z (tu-zotʁ). Même statut.
    TOUS_AUTRES = /\b(tou)s(?=\s+autres\b)/i
    # Réécriture d'une correspondance de S_H_LU_Z : genti|males|tran + z
    # (Z en capitales).
    S_H_EN_Z = ->(m) { [m[1], m[2]&.chop, m[3]].compact.join + (m[0].end_with?('H') ? 'Z' : 'z') }

    # @private
    def entree_espeak(line)
      line.gsub(/-([Tt])-(?=[[:alpha:]])/, ' \\1')
          .gsub(/\b([Qq]u)['’](?=[^\s'’aeiouyhàâäéèêëîïôöùûüœAEIOUYHÀÂÄÉÈÊËÎÏÔÖÙÛÜŒ])/, '\\1’ ')
          .gsub(/([éÉ])(c)(us)\b/i, '\\1\\2ues')
          .gsub(/(?<=si)ed(s?)\b/i, 'é\\1')
          .gsub(ANGLAIS_LEXICAL) { |m| ANGLAIS.fetch(m.downcase) }
          .gsub(HIATUS_BIBLIQUES) { |m| m.sub(/[oO]/) { |o| o == 'o' ? 'ô' : 'Ô' } }
          .gsub(AARON, '\1\2')
          .gsub(S_H_LU_Z) { S_H_EN_Z.call(Regexp.last_match) }
          .gsub(/(?<=[oO][uU])ï/, 'hi').gsub(/(?<=[oO][uU])Ï/, 'HI')
          .gsub(/(?<=[aAoO])ï(?=(?:es?|les?)?\b)/, 'hi').gsub(/(?<=[aAoO])Ï(?=(?:ES?|LES?)?\b)/, 'HI')
          .gsub(/(?<=[sxzSXZ]-)([yY])(?![[:alpha:]])/) { Regexp.last_match(1) == 'y' ? 'zi' : 'ZI' }
          .gsub(/(?<=-)([yY])(?![[:alpha:]])/) { Regexp.last_match(1) == 'y' ? 'i' : 'I' }
          .gsub(AMER) { |mot| mot.sub(/er/i) { |er| er == 'ER' ? 'ÈRE' : 'ère' } }
          .gsub(TOUS_S_MUET, '\1').gsub(TOUS_AUTRES, '\1x')
          .gsub(MOT_REPETE_EN_COMPOSE) { mot_repete_lu(Regexp.last_match) }
          .gsub(TRAIT_UNION_AVANT_VOYELLE) { sans_liaison_en_compose?(Regexp.last_match) ? '-' : ' ' }
          .gsub(DE_SON_AVANT_VOYELLE, '\1,')
    end

    # Ce trait d'union (une correspondance de TRAIT_UNION_AVANT_VOYELLE)
    # reste-t-il, pour qu'aucune liaison ne le franchisse ? Oui après un
    # premier mot en -s, -x ou -z qui n'est pas un mot liant : c'est un nom,
    # dont la consonne finale ne se lie pas en composé (porcs-épics ->
    # pɔʁk-e-pik, guets-apens, arcs-en-ciel, nez-à-nez, Jules-Antoine). La
    # liaison passe :
    # - après un mot liant (mot_liant? : quelques-uns, beaux-arts,
    #   sous-entendu, très-humble, trois-étoiles, bas-empire) ;
    # - devant « en » final, après un verbe (fais-en, parlons-en) ;
    # - entre deux mots à majuscule dont le second est au pluriel
    #   (États-Unis, Champs-Élysées, Pyrénées-Atlantiques) ;
    # - après un nom pluriel en -es suivi directement d'un autre mot, hors
    #   noms propres : un couple libre de deux noms, lu comme deux mots
    #   (poètes-éditeurs -> pɔ-ɛ-tə-ze-di-tœʁ, hommes-oiseaux). Les composés
    #   figés finissent par une consonne + s (porcs, guets, arcs) ou passent
    #   par à, au, aux, en (bêtes-à-corne), et ne se lient pas.
    # @private
    def sans_liaison_en_compose?(trait)
      gauche = trait.pre_match[/[[:alpha:]]+\z/].to_s
      return false if !gauche.match?(/[sxz]\z/i) || mot_liant?(gauche)

      suite = trait.post_match
      return false if suite.match?(/\Aen(?![[:alpha:]-])/i)

      droite = suite[/\A[[:alpha:]]+/].to_s
      if gauche.match?(/\A\p{Lu}/) && droite.match?(/\A\p{Lu}/)
        !droite.match?(/[sx]\z/i)
      else
        !gauche.match?(/es\z/i) || suite.match?(/\A(?:à|aux?|en)-/i)
      end
    end

    # Le même mot de part et d'autre de « à » ou « en » (une correspondance de
    # MOT_REPETE_EN_COMPOSE) : lu d'un tenant, sauf un nom en -s, -x ou -z,
    # dont la consonne ne se lie pas (nez-à-nez, dos-à-dos, corps-à-corps).
    # @private
    def mot_repete_lu(repete)
      mot = repete[1]
      return repete[0] if mot.match?(/[sxz]\z/i) && !mot_liant?(mot) && !mot.casecmp?('vis')

      "#{mot} #{repete[2]} #{repete[3]}"
    end

    # Mot après lequel la liaison se fait en composé : déterminant,
    # préposition, nombre, adjectif qui se place avant le nom (listes de
    # mots_outils.rb), ou l'un de MOTS_LIANTS_EN_PLUS.
    # @private
    def mot_liant?(mot)
      mot = mot.downcase
      DETERMINANTS.key?(mot) || PREPOSITIONS.key?(mot) || ADJECTIFS_ANTEPOSES.include?(mot) ||
        MOTS_LIANTS_EN_PLUS.include?(mot)
    end

    # Nombre de bascules d'espeak-ng vers une autre langue que le français
    # (marqueurs « (en) » ; 0 si le backend ne les donne pas).
    # @private
    def changements_de_langue(raw) = raw.to_s.scan(/\((?!fr\))[a-z]{2,3}\)/).size

    # Réécritures d'un vers qu'espeak-ng a lu en partie à l'anglaise, dans
    # l'ordre où les essayer : « th » (reecrire_th) ; puis, en plus, sans
    # apostrophe interne devant h ou consonne — c'est elle qui déclenche la
    # bascule : « qu' » + h est détaché (qu'hier -> qu' hier, lu k jɛʁ ;
    # collé, « quhier » se lirait kje), les autres apostrophes sont retirées
    # (d'aujourd'hui -> d'aujourdhui, grand'mères -> grandmères) — en second
    # seulement, car l'élision change la lecture (d'Esther). Une élision
    # devant voyelle garde son apostrophe : sans elle, « c'est » devient
    # « cest » (sɛst) et « qu'il » « quil ». Règles générales, aucun mot
    # codé en dur.
    # @private
    def relectures(line)
      th = reecrire_th(lire_en_francais(line))
      sans = th.gsub(/\b(qu)['’](?=h)/i, '\\1’ ')
               .gsub(/(?<=[[:alpha:]])['’](?=[^\W\d_aeiouyàâäéèêëîïôöùûüœæ])/i, '')
      [th, sans].uniq - [line]
    end

    # Mots français qu'espeak-ng lit à l'anglaise, par une règle de sa voix
    # française qui bascule sur une suite de lettres (« do » + s, r + « un »,
    # « -cut »…) : réécrits pour lui seul, d'une graphie qui le garde en
    # français et donne les mêmes sons. Appliqué aux seuls vers qui basculent
    # (relectures) ; les mots du vers gardent leurs lettres. Des motifs
    # d'écriture, sauf dix mots seuls (2.1 e) :
    # - « dos » (dɒs) -> « dau » (do, sans liaison : dos à dos -> do-a-do) ;
    # - r + « un(t)s » (bruns, embruns, emprunts : bɹʌnz) -> « rhun(t)s » (bʁœ̃) ;
    # - « coud(s) », « moud(s) » et leurs composés (kaʊd) -> « cou » (ku) ;
    # - e + « maill » (semailles, remailler : sɪmeɪlz) -> « mâill » (səmaj) ;
    # - l ou r + « sons » (traversons, versons, valsons : vɜːsənz) -> « çons » ;
    # - « -écut » (vécut, survécut : veɪkʌt) -> « -écu » ;
    # - « -ife(s) » après une première syllabe (pontife, calife : pɒntaɪf) ->
    #   « -iffe » ; life, knife, wife restent lus à l'anglaise ;
    # - i + p + voyelle + d (insipide, bipède, vélocipède : ɪnsɪpaɪd) -> « pp » ;
    # - emprunts lus à la française : spleen -> « spline » (splin), oued ->
    #   « ouèd » (wɛd), lied -> « lide » (lid), puzzle -> « pœuzle » (pœzl),
    #   toundra -> « toûndra » (tun-dʁa) ;
    # - « -y(s) » final après une consonne, dans un mot qui a déjà une voyelle
    #   (Valéry, Rémy, Henry, Nancy, Neuilly, papy : valeɪɹi) -> « -i » ; les
    #   mots anglais en -y se lisent alors à la française eux aussi (city,
    #   whisky, dandys ; lady -> la-di) ; my, by, why restent anglais ;
    #   avant cela, deux mots seuls en « -illy », où « -illi » se lirait
    #   comme Chantilly (ʃɑ̃-ti-ji) : Piccadilly, et Billy avec ses composés
    #   hillbilly, rockabilly -> « -ili » (pi-ka-di-li, bi-li) ;
    # - « -old » après trois lettres (Léopold, Hérold, Arnold) -> « -olde » ;
    #   « -fred » (Alfred, Manfred) -> « -frèd » ; « gh » après a, o devant
    #   r, d (maghrébin, Baghdad) -> « g » ; nom à majuscule en « -med »
    #   (Mohammed, Ahmed : məʊhamɪd) -> « -mèd » ;
    # - deux autres mots seuls : Saint-Cloud (klaʊd) -> « Saint-Clou »,
    #   solder (sɒldə) -> « soldé ».
    LUS_EN_FRANCAIS = [
      [/\bdos\b/i, 'dau'],
      [/(?<=r)un(?=t?s\b)/i, 'hun'],
      [/\b((?:re|dé)?[cm]ou)ds?\b/i, nil], # le mot sans son d : 1er groupe
      [/(?<=e)mail(?=l)/i, 'mâil'],
      [/(?<=[lr])s(?=ons\b)/i, 'ç'],
      [/(?<=(?-i:[éÉ]))cut\b/i, 'cu'],
      [/(?<=(?-i:[[:alpha:]]{3}))ife(?=s?\b)/i, 'iffe'],
      [/(?<=i)p(?=[ieèéo]d)/i, 'pp'],
      [/\bspleen(?=s?\b)/i, 'spline'],
      [/\boued(?=s?\b)/i, 'ouèd'],
      [/\blied(?=s?\b)/i, 'lide'],
      [/\bpuzzle(?=s?\b)/i, 'pœuzle'],
      [/(?<=t)ou(?=ndra)/i, 'oû'],
      [/\b(?:piccadi|(?:hill|rocka)?bi)\Klly(?=s?\b)/i, 'li'],
      [/\b[[:alpha:]]*[aeiouéèêëàâîïôûœ][[:alpha:]]*[b-df-hj-np-tv-xz]\Ky(?=s?\b)/i, 'i'],
      [/(?<=(?-i:[[:alpha:]]{3}))old\b/i, 'olde'],
      [/(?<=fr)ed\b/i, 'èd'],
      [/\b[[:upper:]][[:alpha:]]*m\Ked\b/, 'èd'], # noms seulement : pas « timed »
      [/(?<=saint[- ]clou)d\b/i, ''],
      [/\bsolder\b/i, 'soldé'],
      [/(?<=[ao])gh(?=[rd])/i, 'g']
    ].freeze

    # @private
    def lire_en_francais(line)
      LUS_EN_FRANCAIS.reduce(line) do |texte, (motif, graphie)|
        texte.gsub(motif) { |m| graphie ? casse_de(m, graphie) : Regexp.last_match(1) }
      end
    end

    # +graphie+ dans la casse de +ecrit+ (DOS -> DAU, Dos -> Dau).
    # @private
    def casse_de(ecrit, graphie)
      return graphie if ecrit == ecrit.downcase
      return graphie.upcase if ecrit.length > 1 && ecrit == ecrit.upcase

      graphie.sub(/\A./, &:upcase)
    end

    # Pluriel d'un emprunt lu à l'anglaise (parkings, halls, pulls, tanks,
    # tramways) : espeak-ng en dit le s (pɑːkɪŋz), que le français ne dit pas
    # — le pluriel se lit comme le singulier. Dans un vers qui bascule encore
    # après les relectures, chaque mot en minuscules d'au moins cinq lettres
    # terminé par un seul s, et qui bascule lu seul, est lu sans son s. Pas
    # les mots plus courts (is, has, news) ni ceux en -ss (express, stress) ;
    # « blues », dont le s se dit, est le seul mot excepté (2.1 e). Gardé si
    # le vers bascule moins ou si le s final lu a disparu.
    PLURIEL_D_EMPRUNT = /\b[[:lower:]]{3,}[^s\W\d_]s\b/
    S_FINAL_DIT = %w[blues].freeze

    # @private
    def relire_au_singulier(line, raw)
      return raw unless changements_de_langue(raw).positive? && line.match?(PLURIEL_D_EMPRUNT)

      singulier = line.gsub(PLURIEL_D_EMPRUNT) do |mot|
        next mot if S_FINAL_DIT.include?(mot) || changements_de_langue(espeak_brut(mot)).zero?

        mot.chop
      end
      singulier == line ? raw : espeak_brut(singulier)
    end

    # Diphtongues d'un mot lu à l'anglaise par espeak-ng, dites à la
    # française, en une syllabe : steak -> stɛk (et non ste-ik), mail -> mɛl,
    # bye -> baj, wifi -> waj-faj, boy -> bɔj, Pound -> pawnd. « iə » (Lear)
    # s'écrit comme i + ə de deux syllabes (Wikipedia) : c'est l'aligneur
    # qui en dit le r écrit ou le « -ia » (voyelle_ir_final_d_emprunt,
    # voyelle_ia_final_d_emprunt). Dans les passages
    # « (en) » seulement.
    DIPHTONGUES_ANGLAISES = { 'eɪ' => 'ɛ', 'aɪ' => 'aj', 'ɔɪ' => 'ɔj', 'aʊ' => 'aw' }.freeze
    DIPHTONGUE_ANGLAISE = Regexp.union(DIPHTONGUES_ANGLAISES.keys)

    # @private
    def diphtongues_a_la_francaise(raw)
      raw.gsub(/\(en\).*?(?=\([a-z]{2,3}\)|\z)/m) { |lu| lu.gsub(DIPHTONGUE_ANGLAISE, DIPHTONGUES_ANGLAISES) }
    end

    # « th » se lit t en français (Mithridate, éther, Parthe) : réécrit pour
    # espeak-ng seulement — en fin de mot (s du pluriel compris) « -ther »
    # en « -tère » (éther, Esther, Luther : r prononcé), « -eth » en « -ète »
    # (Macbeth, Élisabeth : ɛt), « th » en « te » (Judith -> Judite, luths ->
    # lutes : t prononcé) ; « t » ailleurs. Les mots du vers, eux, gardent
    # leur « th » (digramme th -> t de l'aligneur).
    # @private
    def reecrire_th(line)
      line.gsub(/([Tt])her(?=s?\b)/, '\\1ère').gsub(/eth(?=s?\b)/, 'ète')
          .gsub(/([Tt])h(?=s?\b)/, '\\1e').gsub(/([Tt])h(?=[[:alpha:]])/, '\\1')
    end
  end

  # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
  private_class_method :mots_composes, :sans_liaison_en_compose?, :mot_repete_lu, :mot_liant?, :casse_de,
                       :lire_en_francais, :relire_au_singulier, :diphtongues_a_la_francaise
end
