# frozen_string_literal: true

# Règles d'alignement lettres/phones ajoutées à Scansion::Aligneur (incluses
# dans le Struct) : lettres muettes, consonnes redoublées devant le même son,
# « sch », voyelle après un glide y/ï/i, synérèse d'un i lu voyelle,
# e interne muet devant une voyelle. Même contrat que les règles de
# syllabification.rb : true si la règle s'applique (lettres consommées),
# nil sinon.
module Scansion
  # Mots dont le l final est muet (outil -> uti, fusil -> fyzi)
  L_FINAL_MUET = %w[outil outils fusil fusils gentil gentils sourcil sourcils persil chenil chenils
                    nombril nombrils baril barils fournil grésil coutil].freeze

  # Règles de Scansion::Aligneur rangées à part (voir l'en-tête du fichier).
  # @private
  module ReglesAlignement
    # terminaison muette : le segment unique est le phone initial du mot
    # suivant (noms célestes -> nɔ̃selɛst, est son -> ɛsɔ̃, nœud de ->
    # nødə, vieux sperme -> vjøspɛʁm). Mais quand espeak-ng a dupliqué le
    # phone (cher raison -> ʁʁɛz), chaque mot prend le sien.
    # (le mot élidé c' commence par s : citoyens, c'est -> si-twa-jɛ̃-sɛ ;
    # mais Brest, c'est garde son « st », qu'espeak-ng prononce)
    def consonne_finale_avant_attaque_suivante(head)
      return unless mot_suivant

      onset = if mot_suivant == 'c'
                's' unless segs[curseur + 1].to_s[0] == Scansion.consonne_attendue(mot[i + 1].to_s, mot[i + 2].to_s)
              else
                Scansion.consonne_attendue(mot_suivant[0].to_s, mot_suivant[1].to_s)
              end
      return unless Scansion.finale_muette_depuis?(mot, i) && onset == head[0] &&
                    !(segs[curseur + 1] && segs[curseur + 1][0] == head[0]) &&
                    !finale_prononcee?(onset)

      self.i = n
      true
    end

    # espeak-ng a prononcé la terminaison (respect qui -> ʁɛspɛkt-ki, respects
    # que, abjects qu'un, aspects charmants) : la tête est la consonne du mot,
    # suivie des consonnes des lettres suivantes (au moins une), puis de
    # l'attaque du mot suivant (« ch » : ʃ ou k, charmants, chaos) ; les
    # lettres restantes sont muettes (s). Pas « est stérile » : le t lu
    # après le s est celui de stérile.
    def finale_prononcee?(onset)
      reste = mot[(i + 1)..].to_s.chars
      lues = reste.each_with_index.take_while do |c, k|
        segs[curseur + 1 + k].to_s == Scansion.consonne_attendue(c, reste[k + 1].to_s)
      end.size
      attaque = segs[curseur + 1 + lues].to_s[0]
      lues.positive? && (lues == reste.size || Scansion.finale_muette_depuis?(mot, i + 1 + lues)) &&
        (attaque == onset || (mot_suivant.start_with?('ch') && %w[ʃ k].include?(attaque)))
    end

    # une nasale en coda que le mot suivant commence aussi par cette nasale
    # peut être l'initiale du mot suivant (quand nous -> kɑ̃-nu : le n
    # appartient à « nous ») : si la nasale suit une voyelle, que le reste du
    # mot courant est une terminaison muette et que la tête est suivie d'une
    # voyelle ou d'un glide (rond noir -> ʁɔ̃-nwaʁ), ne pas consommer ici (sinon « nous nous » perdrait son n)
    # (pas quand la fin de mot porte une voyelle prononcée : devenu norme,
    # ni pour -ment quand espeak-ng a lu ɑ̃ puis l'attaque du mot suivant :
    # mouvement mon -> muv-mɑ̃-mɔ̃)
    def consonne_nasale_attaque_suivante(ch, head, exp)
      tail = mot[(i + 1)..].to_s
      return unless mot_suivant && mot_suivant[0] == ch && head[0] == exp &&
                    ch.match?(/[nm]/) && i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) &&
                    tail.match?(FINALES_MUETTES) &&
                    segs[curseur + 1] && segs[curseur + 1][0].match?(VOYELLE_OU_GLIDE) &&
                    (!tail.match?(LETTRE_VOYELLE) || tail.match?(/\Aents?\z/)) &&
                    !(tail.match?(/\Aents?\z/) && segs[curseur + 1].start_with?('ɑ̃') &&
                      segs[curseur + 2].to_s[0] == head[0])

      self.i = n
      true
    end

    # Lettres muettes (aucun phone) :
    #  - c devant q (acquis -> aki)
    #  - c après x devant e/i/y : le s est déjà dans x -> ks (excès -> ɛksɛ)
    #  - s/x de lesquels, desquels, auxquels, mesdames (le-kɛl, me-dam)
    #  - q final qu'espeak-ng ne dit pas : « cinq mille » -> sɛ̃-mil (seul cas :
    #    ailleurs il dit sɛ̃k, et kɔk pour « coq »)
    def consonne_lettre_muette(ch, head)
      silent = (ch == 'c' && mot[i + 1] == 'q' && head[0] == 'k') ||
               (ch == 'c' && i.positive? && mot[i - 1] == 'x' &&
                VOYELLES_ADOUCISSANTES.include?(mot[i + 1].to_s) && head[0] != 's') ||
               (i == 2 && mot.match?(/\A(?:[ldm]es|aux)[qd]/) && %w[s x].include?(ch) &&
                !%w[s z].include?(head[0])) ||
               (ch == 'q' && i == n - 1 && head[0] != 'k')
      return unless silent

      self.i += 1
      true
    end

    # 2e lettre d'une consonne redoublée en fin de mot (telle, belle,
    # celle) devant un mot qui commence par le même son : le phone en tête
    # est l'attaque du mot suivant (telle la nuit ->
    # tɛ-lə-la-nyi), pas un écho de la consonne déjà émise.
    def consonne_double_avant_meme_attaque(ch, head)
      return unless i.positive? && mot[i - 1] == ch && sortie.last && sortie.last[0] == head &&
                    mot_suivant && mot[(i + 1)..].to_s.match?(/\A(?:es?|ent)?\z/) &&
                    Scansion.consonne_attendue(mot_suivant[0].to_s, mot_suivant[1].to_s) == head[0]

      self.i += 1
      self.cons_prec = ch
      true
    end

    # n dit ŋ devant k, dans un emprunt (tank -> taŋk, punk, bunker) ; le n
    # n'a pas été absorbé en nasale (absorber_nasale_fermante).
    def consonne_n_velaire(ch, head)
      return unless ch == 'n' && mot[i + 1] == 'k' && head[0] == 'ŋ'

      sortie << [head, false]
      self.curseur += 1
      self.i += 1
      self.cons_prec = ch
      true
    end

    # Les voyelles d'un mot lu à l'anglaise.
    def voyelle_d_emprunt(ch, head)
      voyelle_er_final_d_emprunt(ch, head) || voyelle_aj(ch, head) || voyelle_aw(ch, head) ||
        voyelle_ir_final_d_emprunt(ch, head) || voyelle_ia_final_d_emprunt(ch, head)
    end

    # « -er(s) » final face à un schwa : la finale d'un emprunt lu à l'anglaise
    # (bunker -> bʌŋkə, poker, scooter, steamer), qu'espeak-ng ne rend jamais
    # ainsi pour un mot français (e ou ɛʁ). Dite à la française, œʁ :
    # baŋ-kœʁ, po-kœʁ — laissé, ce schwa tombait comme un e muet final, et
    # le mot perdait une syllabe (pok). Pas après une lettre voyelle.
    def voyelle_er_final_d_emprunt(ch, head)
      return unless ch == 'e' && head == SCHWA && i.positive? && mot[i..].match?(/\Aers?\z/) &&
                    !mot[i - 1].match?(LETTRE_VOYELLE) && # Vermeer : voir e_apres_voyelle_avant_finale
                    segs[curseur + 1].to_s[0] != 'ʁ' # le r est déjà dit

      sortie << ['œ', false] << ['ʁ', false]
      self.curseur += 1
      self.i = n
      self.voyelle_prec = false
      true
    end

    # e, i, u ou y face à « aj » : la diphtongue d'un mot lu à l'anglaise
    # (bye -> baj, wifi -> waj-faj, Weil -> wajl), qu'écrivent une lettre ou
    # deux (ye, ie, ei, uy). Aucun mot français n'écrit a + j ainsi (paille :
    # la lettre est a), sauf « oy » (voyez -> vwa-je), exclu.
    def voyelle_aj(ch, head)
      return unless %w[e i u y].include?(ch) && head == 'a' && segs[curseur + 1] == 'j' &&
                    !(i.positive? && mot[i - 1] == 'o') && # voyez, foyer : « oy » -> wa-j
                    !mot[i..].match?(/\Ae(?:s|nt)?\z/) # e final devant « ailleurs » : a-j est au mot suivant

      sortie << ['a', false] << ['j', false]
      self.curseur += 2
      self.i += %w[e i y].include?(mot[i + 1]) ? 2 : 1
      self.voyelle_prec = true
      true
    end

    # « ou », « ow » face à « aw » : la diphtongue d'un mot lu à l'anglaise
    # (Pound -> pawnd, Brown -> bʁawn, cloud -> klawd).
    def voyelle_aw(ch, head)
      return unless ch == 'o' && head == 'a' && segs[curseur + 1] == 'w' && %w[u w].include?(mot[i + 1])

      sortie << ['a', false] << ['w', false]
      self.curseur += 2
      self.i += 2
      self.voyelle_prec = true
      true
    end

    # « -ear(e) », « -eer », « -ier », « -ere » finals face à « iə » : le r
    # écrit d'un mot lu à l'anglaise se dit en français (Lear -> liʁ,
    # Shakespeare -> ʃɛk-spiʁ). Sans r écrit : voyelle_ia_final_d_emprunt.
    def voyelle_ir_final_d_emprunt(_ch, head)
      return unless head.start_with?("i#{SCHWA}") && mot[i..].match?(/\A(?:(?:e[ae]|ie)re?|ere)s?\z/)

      sortie << ['i', false] << ['ʁ', false]
      head.length > 2 ? segs[curseur] = head[2..] : self.curseur += 1
      self.i = n
      self.voyelle_prec = false
      true
    end

    # « -ia(s) » final face à « iə » : la finale d'un mot lu à l'anglaise
    # (Wikipédia -> wɪkipeɪdiə), dite à la française, ja, comme espeak-ng la
    # rend pour un mot français (média -> me-dja) — laissé, ce schwa tombait
    # comme un e muet final (wi-ki-pɛ-di).
    def voyelle_ia_final_d_emprunt(ch, head)
      return unless ch == 'i' && head.start_with?("i#{SCHWA}") && mot[i..].match?(/\Aias?\z/)

      sortie << ['j', false] << ['a', false]
      head.length > 2 ? segs[curseur] = head[2..] : self.curseur += 1
      self.i = n
      self.voyelle_prec = true
      true
    end

    # « sch » -> ʃ (Eschyle, Porsche)
    def consonne_sch(ch, head)
      return unless ch == 's' && mot[i + 1, 2] == 'ch' && head[0] == 'ʃ'

      sortie << [head, false]
      self.curseur += 1
      self.i += 3
      self.cons_prec = 'ch'
      true
    end

    # voyelle après y/ï/i dont le glide j n'a pas été pris par la lettre
    # précédente (Loyola, païen, essuya, déployée, alleluia) : cette voyelle
    # prend le glide ET le segment voyelle qui le suit, sinon ce dernier
    # reste en fin de mot.
    def voyelle_apres_glide_y(head)
      return unless i.positive? && %w[y ï i].include?(mot[i - 1]) && head == 'j' &&
                    segs[curseur + 1] && segs[curseur + 1][0].match?(PHONEME_VOYELLE) &&
                    !(i + 1 == n && suivant_vocalique)

      sortie << [head, false]
      self.curseur += 1
      # une suite fondue avec la voyelle initiale du mot suivant (voyant un
      # -> « ɑ̃œ̃ ») : ne prendre que la première voyelle
      units = segs[curseur].scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/o)
      if suivant_vocalique && units.size > 1
        sortie << [units.first, false]
        segs[curseur] = segs[curseur][units.first.length..]
        self.coupe_serie = true
      else
        sortie << [segs[curseur], false]
        self.curseur += 1
      end
      self.cons_prec = nil
      self.voyelle_prec = true
      # digramme (joyeux : eu -> ø) : les deux lettres ; un n/m après la
      # voyelle n'est absorbé que si espeak-ng l'a lue nasale (moyen -> mwa-jɛ̃,
      # mais moyenne, Troyenne -> mwa-jɛn : le n reste une consonne)
      eat = DIGRAPHE_UN_PHONEME.key?(mot[i, 2]) ? 2 : 1
      if sortie.last[0].match?(/\u0303/)
        absorber_nasale_fermante(eat, false)
      else
        self.i += eat
      end
      true
    end

    # « i » après y devant deux glides (voyions -> vwaj-jɔ̃,
    # croyiez -> kʁwaj-je) : le i prend le premier j ; la voyelle suivante prend
    # le second avec sa voyelle (voyelle_apres_glide_y).
    def voyelle_i_apres_y_double_j(ch, head)
      return unless ch == 'i' && i.positive? && mot[i - 1] == 'y' && head == 'j' &&
                    segs[curseur + 1] == 'j' && Scansion.lettre_voyelle?(mot[i + 1])

      sortie << [head, false]
      self.curseur += 1
      self.i += 1
      self.cons_prec = nil
      self.voyelle_prec = false
      true
    end

    # SYNÉRÈSE (sans diérèse) : un « i » devant une lettre voyelle du même
    # mot, après UNE consonne, est le glide j, même quand espeak-ng l'a lu
    # voyelle (rien, riant, rieur en tête de phrase -> « iɛ̃ », « iɑ̃ »,
    # alors qu'il lit ʁjɛ̃ ailleurs, comme bjɛ̃, ljɛ̃, sjɛ̃). Après
    # consonne + l/r (prier, client, oublier), la diérèse reste : i voyelle.
    def voyelle_i_synerese(ch, head)
      return unless !dierese_i_active? && ch == 'i' && i.positive? &&
                    Scansion.lettre_voyelle?(mot[i + 1]) && !Scansion.lettre_voyelle?(mot[i - 1]) &&
                    # la voyelle suivante est écrite dans le mot, pas une queue
                    # muette (choisie au : « io » = i + o du mot suivant)
                    !Scansion.finale_e_muet?(mot, i + 1) && !Scansion.finale_ent?(mot, i + 1) &&
                    !(%w[l r].include?(mot[i - 1]) && i >= 2 && !Scansion.lettre_voyelle?(mot[i - 2])) &&
                    head.match?(/\Ai#{PHONEME_VOYELLE.source}/o)

      sortie << ['j', false]
      segs[curseur] = head[1..]
      self.i += 1
      self.cons_prec = nil
      self.voyelle_prec = false
      true
    end

    # DIÉRÈSE OBLIGATOIRE après consonne + l/r (tous régimes) : un « u »
    # devant une lettre voyelle autre que i/y, que espeak-ng a fondu avec
    # elle (« yɛ »), est la voyelle y, et la voyelle suivante forme une
    # syllabe de plus : cruel -> kʁy-ɛl, truelle -> tʁy-ɛl, fluet -> fly-ɛ,
    # gluant -> gly-ɑ̃, influence -> ɛ̃-fly-ɑ̃s. Pas devant i (bruit, pluie,
    # fruit -> ɥi), sauf les radicaux de UI_VOYELLE (fluide -> fly-id,
    # druide -> dʁy-id : règle lexicale, aucun critère ne les sépare de
    # bruit) ; un e muet final ou -ent (crue, ils concluent) n'a pas de
    # voyelle dans la sortie d'espeak-ng, la suite « y » seule n'est pas scindée.
    def voyelle_u_apres_groupe_liquide(ch, head)
      return unless ch == 'u' && i >= 2 && %w[l r].include?(mot[i - 1]) &&
                    !Scansion.lettre_voyelle?(mot[i - 2]) &&
                    Scansion.lettre_voyelle?(mot[i + 1]) &&
                    (!%w[i y ï].include?(mot[i + 1]) || mot.match?(UI_VOYELLE)) &&
                    head.match?(/\Ay#{PHONEME_VOYELLE.source}/o)

      sortie << ['y', false]
      segs[curseur] = head[1..]
      self.i += 1
      self.cons_prec = nil
      self.voyelle_prec = true
      true
    end

    # « ay » suivi d'un i dans la suite d'espeak-ng n'est pas un écho du
    # digramme : pays, paysan, paysage -> pɛ-i (le y se prononce i après la
    # voyelle) ; le a prend ɛ, le y prend ce i (règle 2.7 f)
    def ay_voyelle_i?(rest) = mot[i, 2] == 'ay' && rest == 'i'

    # e interne devant une lettre voyelle, face à une tête consonne ou glide :
    # muet, il ne fait qu’écrire la voyelle qui suit (asseoir -> a-swaʁ,
    # surseoir -> syʁ-swaʁ ; et non a-sə-waʁ)
    def e_avant_lettre_voyelle(head)
      return unless Scansion.lettre_voyelle?(mot[i + 1]) && !head[0].match?(PHONEME_VOYELLE)

      e_muet
    end

    # « ou » devant un e muet (jouent, louerait, échouera) qu'espeak-ng rend
    # par un glide « w » sans voyelle après lui (ils jouent -> ilʒw, louerait
    # -> lwʁɛ), ou suivi de la voyelle du mot suivant (ils jouent avec ->
    # ʒwavɛk) : le « ou » est la voyelle u (ʒu, lu-ʁɛ, ʒu-a-vɛk).
    def voyelle_ou_sans_noyau(ch, head)
      suivant = segs[curseur + 1].to_s
      return unless ch == 'o' && mot[i + 1] == 'u' && head == 'w' && mot[i + 2] == 'e' &&
                    (suivant == SCHWA || !suivant[0].to_s.match?(PHONEME_VOYELLE) ||
                     # la voyelle qui suit est celle du mot suivant (ils jouent avec -> ʒwavɛk)
                     (suivant_vocalique && mot[(i + 2)..].match?(/\Ae(?:s|nt)?\z/)))

      sortie << ['u', false]
      self.curseur += 1
      self.i += 2
      self.voyelle_prec = true
      true
    end

    # e interne après une lettre voyelle, devant une consonne puis une autre
    # voyelle du mot (dévouement, crierai, paiement, louerait -> de-vu-mɑ̃,
    # kʁi-ʁe, pɛ-mɑ̃, lu-ʁɛ) : muet, dans les deux modes (en vers classique
    # non plus, il ne compte pas) ; pas le e de -er/-ez/-et (appuyer, jouet).
    # Pas après « gu »/« qu » (le u y est muet : fatiguera), ni pour un e
    # final (-e, -es, -ent : voir e_final_apres_voyelle) ; seulement quand
    # espeak-ng n'en a pas fait une voyelle (tête consonne ; après « u », un
    # schwa seul est retiré : dénuement -> denyəmɑ̃ -> de-ny-mɑ̃ ; ailleurs le
    # schwa d'espeak reste : Gnossienne -> njɔ-sjɛn).
    def e_interne_apres_voyelle(head)
      return unless i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) && !mot[i - 2, 2].to_s.match?(/[gq]u/) &&
                    # après y, le glide j attend sa voyelle (moyenne, Troyenne -> mwa-jɛn) :
                    # voyelle_apres_glide_y
                    !(mot[i - 1] == 'y' && head == 'j') &&
                    !Scansion.finale_e_muet?(mot, i) && !Scansion.finale_ent?(mot, i) &&
                    ((head == SCHWA && mot[i - 1] == 'u') || !head[0].match?(PHONEME_VOYELLE)) &&
                    mot[(i + 1)..].to_s.match?(/\A[^aeiouyàâäéèêëîïôöùûüœ]+[aeiouyàâäéèêëîïôöùûüœ]/)

      self.curseur += 1 if head == SCHWA
      e_muet
    end

    # e muet après une lettre voyelle, dans le mot ou devant sa finale, ou
    # après la diphtongue d'un mot lu à l'anglaise.
    def e_apres_voyelle(head)
      e_interne_apres_voyelle(head) || e_apres_voyelle_avant_finale(head) || e_apres_diphtongue_anglaise
    end

    # e après « a » + consonne lu ɛ, ou « i », « y » + consonne lu aj : le e
    # muet de l'anglais, qui a fait la diphtongue (Facebook -> fɛs-buk,
    # Shakespeare, pacemaker, timed ; et non fɛ-sə-buk). Un a seul n'est
    # jamais ɛ en français, ni un i « aj ».
    def e_apres_diphtongue_anglaise
      return unless i >= 2 && !mot[i - 1].match?(LETTRE_VOYELLE) && sortie.size >= 3

      sons = sortie.last(3).map(&:first)
      return unless (mot[i - 2] == 'a' && sons[1] == 'ɛ') || (%w[i y].include?(mot[i - 2]) && sons[0, 2] == %w[a j])

      e_muet
    end

    # e après une lettre voyelle, devant la ou les consonnes finales du mot,
    # quand espeak-ng n'en a pas fait une voyelle : il écrit avec elle un seul
    # son, dans un emprunt (spleen -> splin, tweed -> twid, week -> wik, lied
    # -> lid ; et non spli-ən, li-əd). Un mot français y a toujours une
    # voyelle en face (pied, ciel, duel, Noël), ou finit en -e, -es, -ent
    # (voir e_final_apres_voyelle).
    def e_apres_voyelle_avant_finale(head)
      return unless i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) && !mot[i - 2, 2].to_s.match?(/[gq]u/) &&
                    !(mot[i - 1] == 'y' && head == 'j') &&
                    !Scansion.finale_e_muet?(mot, i) && !Scansion.finale_ent?(mot, i) &&
                    !head[0].to_s.match?(PHONEME_VOYELLE) &&
                    mot[(i + 1)..].to_s.match?(/\A[^aeiouyàâäéèêëîïôöùûüœ]+\z/)

      e_muet
    end
  end
end
