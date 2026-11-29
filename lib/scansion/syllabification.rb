# frozen_string_literal: true

#
# syllabification.rb — cœur du gem scansion : phonétisation (espeak-ng via
# phonemizer_ffi en repli) + alignement lettres/phonèmes + restauration du
# e muet + frontières et compte des syllabes (voir docs/scansion_rules.txt).
# Le point d'entrée du gem est lib/scansion.rb (qui require aussi
# scansion/accents et scansion/cli) ; on peut aussi ne charger que le cœur :
#   require "scansion/syllabification"
# (aucun require de phonemizer_ffi au chargement : les backends sont
# chargés paresseusement dans Scansion.espeak).

require 'open3'
require_relative 'version'
require_relative 'classique'
require_relative 'nombres'
require_relative 'e_caduc'
require_relative 'graphies'
require_relative 'entree_espeak'
require_relative 'regles_alignement'
require_relative 'syllabes'

# Module principal du gem scansion : scansion (syllabification) des vers
# français — phonétisation espeak-ng via phonemizer_ffi, alignement
# lettres/phonèmes, restauration du e muet, diérèses contextuelles et
# comptage des syllabes. Voir docs/scansion_rules.txt pour les règles.
# Points d'entrée : Scansion.process_line / process_lines (paramètre mode:),
# Scansion.detect_mode, Scansion.espeak.
module Scansion
  SCHWA = 'ə'
  # Mètres de vers reconnus (tirage contextuel, règles 3.1/3.2).
  METRES = [6, 8, 10, 12].freeze
  # Mots d'une ligne potentiellement soumis à diérèse (règle 1.12) : « i » suivi
  # d'une voyelle (sauf hier), « u » suivi de é/è/eu ou d'un a final, « ou » suivi de a.
  MOT_DIERESE = /i[aàâäeéèêoôöœu]|u[éè]|ueu|ua|oui|oua/

  PHONEME_VOYELLE = /[aeiouyɛɔəɑøœæɒʌɪ]/
  LETTRE_VOYELLE = /[aeiouyàâäéèêëîïôöùûüœ]/
  # lettres voyelles par lesquelles un mot SUIVANT peut commencer, pour le
  # test du « e oral » dans elidable_final_e? (remet à -> ʁəmɛta n'est pas
  # une élision)
  INITIALE_VOYELLE = /\A[àaâäiîïoôöuùûüywœ]/u
  PHONEME_GLIDE = /\A[jɥw]/
  VOYELLES_ADOUCISSANTES = %w[e i y é è ê].freeze # lettres qui adoucissent c/g

  DIGRAPHES_CONSONNES = {
    'ch' => 'ʃ', 'ph' => 'f', 'th' => 't',
    'qu' => 'k', 'ss' => 's', 'ck' => 'k', 'gn' => 'ɲ'
  }.freeze

  LETTRES_CONSONNES = {
    'b' => 'b', 'd' => 'd', 'f' => 'f', 'j' => 'ʒ', 'k' => 'k',
    'l' => 'l', 'm' => 'm', 'n' => 'n', 'p' => 'p', 'q' => 'k',
    'r' => 'ʁ', 's' => 's', 't' => 't', 'v' => 'v', 'w' => 'w',
    'z' => 'z', 'h' => nil # h est muet
  }.freeze

  # Suites de lettres finales qui peuvent rester non prononcées une fois tous
  # les segments phonétiques consommés. Toute autre chose fait échouer
  # l'alignement (repli sur la sortie brute). Liste littérale (LISTE_FINALES_MUETTES)
  # pour rester lisible ; l'expression régulière en est déduite. Ancrage aux
  # deux extrémités, donc l'ordre des alternatives est sans importance.
  LISTE_FINALES_MUETTES = %w[
    ent ents nt nts nte ntes ns nc ms cs gts ct s t ts d x z p ps g gt
    st ut ôt u au aux eau eaux eux ux ous r n it ds rs c f ufs oeufs m
  ].freeze
  FINALES_MUETTES = /\A(?:#{LISTE_FINALES_MUETTES.map { |t| Regexp.escape(t) }.join('|')})\z/

  # ce qui peut suivre un e muet quasi final avant la terminaison muette :
  # « s » (tables), « ts » (sifflets), « ps », « x » (silex), ou rien (Philippe)
  FINALE_E_MUET = /\A(?:s|ts?|ps|x)?\z/
  # la terminaison après le e de la désinence verbale -ent : « nt » / « nts »
  FINALE_ENT = /\A(?:nts?)\z/

  # digrammes qu'espeak-ng peut rendre par un phone alternatif
  DIGRAPHES_ALT = { 'gn' => 'n' }.freeze

  # digrammes de voyelles prononcés comme un seul noyau syllabique, associés
  # au nombre de voyelles (lettres) qu'espeak-ng émet pour eux (absorber la
  # 2e lettre ; ne pas la laisser manger la voyelle du mot suivant :
  # ou entendre ; ui -> yi)
  DIGRAPHE_UN_PHONEME = { 'ai' => 1, 'au' => 1, 'ou' => 1, 'eu' => 1,
                          'ei' => 1, 'ay' => 1, 'ey' => 1, 'ui' => 2,
                          'ue' => 1, 'oe' => 2 }.freeze # boeufs -> b-øo

  # lettres dont la consonne finale fait liaison devant un mot à initiale
  # vocalique (elle reste donc l'ATTAQUE de la syllabe suivante :
  # les amis -> lɛ-za-mi ; est autre -> ɛ-totʁ ; ils chantent ici ->
  # il-ʃɑ̃t-ti-si)
  # Lettre finale -> sons de liaison possibles (dévoisement compris).
  # « ui » en deux voyelles après consonne + l/r (règle 2.8 h, lexicale) :
  # fluide, fluidité, superfluide, druide, druidesse.
  UI_VOYELLE = /(?:fl|dr)ui(?:d)/

  LETTRES_LIAISON = { 's' => %w[z s], 'x' => %w[z s], 'z' => %w[z s], 'd' => %w[t d],
                      't' => %w[t], 'g' => %w[k g], 'b' => %w[p b], 'n' => %w[n],
                      'm' => %w[m n], 'f' => %w[v] }.freeze

  # consonne finale prononcée avec sa valeur de liaison devant une voyelle
  # (les amis -> lɛzami, quand il -> kɑ̃til, grand ami -> gʁɑ̃tami...)
  LIAISON_FINALE = { 's' => 'z', 'z' => 's', 'd' => 't', 'g' => 'k', 'b' => 'p', 'f' => 'v' }.freeze

  # Monosyllabes grammaticaux à « e fixe » (schwa stable, NON caduc) : jamais
  # élidés devant une consonne, même en mode contemporain — « le passé » ->
  # lə-pa-se (jamais lpa-se), « que me veux-tu » -> kə-mə-vø-ty. Ils ne
  # s'élident que devant une voyelle (élision : « l'ami », « qu'amer »).
  SCHWA_STABLE = %w[le de me te se que qu ne je ce].freeze

  # Déterminants en -es/-x dont le e de liaison reste prononcé devant une
  # voyelle même en mode contemporain (« les yeux » -> le-zjø, « mes yeux »
  # -> me-zjø) ; pour les autres noms/adjectifs en -es (« jambes ouvertes »),
  # la lecture de base du mode contemporain ne compte pas le e de liaison :
  # la règle 1.2 b (Scansion::ECaduc) l'ajoute ensuite.
  PLURAL_ES_DETS = %w[les des mes tes ses ces nos vos leurs].freeze

  # dévoisement final tel que le rend espeak-ng (Austerlitz -> ...lits)
  ASSOURDISSEMENT_FINAL = { 'z' => 's', 'd' => 't', 'b' => 'p', 'g' => 'k', 'v' => 'f' }.freeze

  # Mots fréquents à h aspiré, par RADICAL (correspondance par préfixe :
  # « hiss » couvre hisser, hissera, hissé ; « haut » couvre haute,
  # hauteur, hautain ; « haï » couvre haïr, haïssez). Les radicaux évitent
  # les mots à h muet voisins (héros mais pas héroïne ni héroïque, huit mais
  # pas huître, hors mais pas horizon). Un mot à h aspiré
  # est PHONÉTIQUEMENT à initiale vocalique (le h est muet : « hasard » ->
  # /a-zaʁ/) mais BLOQUE l'élision/la liaison du mot précédent :
  # « le hasard » -> lə-a-zaʁ, jamais *la-zaʁ ; « se hisser » -> sə-i-se,
  # jamais *sise. À contraster avec le h muet : « l'homme » -> lɔm (élision).
  # Voir h_aspiré? / elides_before?.
  H_ASPIRÉ = %w[haie hai haï hache hachur haillon halle halte hamac hameau hanche hangar hant happ
                harangu harass harcel hardi hareng hargn haricot harnais harpe hasard hât hauss haut
                heaume hennir hennis hériss hernie héron héros hêtre heurt hibou hideu hideur hiérarch
                hiss hoch hollandais homard hont hoquet horde hors hotte houle houspill housse hue hué
                huit hurl hutte].freeze

  # Exceptions lexicales (docs/scansion_rules.txt 1.7 c) : le e final de ces
  # mots en -rre est prononcé devant une consonne, aussi en contemporain
  # (guerre -> gɛ-ʁə, tonnerre -> tɔ-nɛ-ʁə). Les mots en -Cre (astre, entre,
  # être, ombre…) n'y figurent plus : la règle générale 1.7 b leur donne
  # leur e devant toute consonne. Devant une voyelle, une pause ou en fin de
  # vers, l'élagage normal s'applique (élision / non compté).
  EXCEPTIONS_E_PRONONCE = %w[guerre tonnerre].freeze

  # Résultat de la scansion d'un vers (voir Scansion.process_line /
  # Scansion.process_lines) :
  # - +text+       : vers d'origine ;
  # - +raw+        : sortie IPA brute d'espeak-ng ;
  # - +phones+     : syllabes séparées par « - » (ex. "la-bɛl-ta-blə-ʁɔ̃d") ;
  # - +syllables+  : nombre de syllabes comptées ;
  # - +aligned+    : true si l'alignement lettres/phonèmes a réussi (false = repli
  #                  sur la sortie brute d'espeak-ng, voir #fallback?) ;
  # - +dierese+    : nombre de diérèses appliquées ;
  # - +word_spans+ : pour chaque mot, { word:, first:, last: } = indices de ses
  #                  syllabes dans +phones+ (nil en repli non aligné) ;
  # - +graphies+   : pour chaque syllabe de +phones+, ses morceaux phonétiques
  #                  (Graphie) avec les lettres de +text+ qui les écrivent
  #                  (nil en repli non aligné).
  Result = Struct.new(:text, :raw, :phones, :syllables, :aligned, :dierese,
                      :word_spans, :graphies, keyword_init: true) do
    # true si le vers est retombé sur la sortie brute d'espeak-ng (pas d'alignement)
    def fallback? = !aligned
  end

  # État mutable de l'alignement d'UN mot orthographique sur les segments
  # phonétiques (voir align_word). Un Struct pour que les méthodes step
  # partagent et modifient l'index de lettre / le curseur de segments sans
  # longue liste de paramètres. step renvoie true (lettre consommée, on
  # continue), :done (arrêt : alignement réussi tôt — terminaison muette alors
  # que les segments sont épuisés) ou false (alignement impossible → le vers
  # entier retombe sur espeak brut).
  Aligner = Struct.new(
    :word, :segs, :out, :tags, :i, :cursor, :n,
    :prev_cons, :prev_vowel_phone, :run_split,
    :next_vowel_initial, :next_word, :prev_fragment, :dierese,
    :dierese_words, :cluster_words, :ent_words, :count_mute_e, :e_words,
    keyword_init: true
  ) do
    include ReglesAlignement

    # Diérèse active pour le mot courant : en mode ciblé (dierese_words
    # renseigné — nil = diérèse globale, [] = aucune), seuls les mots listés
    # sont coupés en deux syllabes.
    def dierese_on?
      dierese_words ? dierese_words.include?(word) : dierese
    end

    # e final d'un mot en -re compté (mode classique) : même ciblage
    # que la diérèse via cluster_words. count_mute_e (1re passe du mode
    # classique) active aussi ce comptage sans activer les diérèses.
    def cluster_on?
      (cluster_words ? cluster_words.include?(word) : (dierese || count_mute_e)) ||
        e_on?
    end

    # e final compté pour ce mot (e_words, ciblage explicite mot à mot :
    # voir Scansion.scan_line) — -es pluriel et -Cre compris.
    def e_on?
      e_words ? e_words.include?(word.to_s.downcase) : false
    end

    # -ent prononcé (3e personne du pluriel : t'arrivent, surgissent, marquent)
    # : ciblage mot à mot uniquement (ent_words), jamais en passe globale.
    def ent_on?
      ent_words ? ent_words.include?(word) : false
    end

    # tags (parallèle à out) : pour chaque paire émise, les lettres
    # [début, fin exclue] du mot consommées par le step qui l'a émise.
    def run
      while i < n
        i0 = i
        k0 = out.size
        r = step
        return false if r == false

        (out.size - k0).times { tags << [i0, [i, n].min] } # un digramme final peut avancer i après n
        break if r == :done
      end
      true
    end

    # Consomme une lettre du mot. Aiguille vers step_vowel / step_consonant.
    def step
      ch = word[i]
      two = word[i, 2]

      if cursor >= segs.size
        rest = word[i..]
        if rest.match?(/\Aents?\z/)
          out << ['ɑ̃', true] if ent_on? # -ent prononcé (3e pl.) : ɑ̃ restauré
          self.i = n # désinence -ent : sinon jamais restaurée
        elsif rest.match?(FINALES_MUETTES)
          return :done
        elsif i.positive? && rest[0] == word[i - 1]
          self.i += 1 # lettre redoublée en toute fin (pierre -> pjɛʁ)
        elsif rest.match?(/\Aes?\z/)
          if i.positive? && word[i - 1].match?(LETTRE_VOYELLE) &&
             !Scansion.cluster_re_pronounced?(word, cluster_on?)
            # e après une lettre voyelle : jamais restauré (gravée)
          else
            out << [SCHWA, true] # e muet final : on le restaure
          end
          self.i += 1
        else
          # plus de phones : les lettres restantes ne peuvent être que muettes
          # (fin de vers) ; on les absorbe plutôt que de faire échouer tout
          # le vers
          self.i = n
        end
        return true
      end

      head = segs[cursor]
      head_vowel = head[0].match?(PHONEME_VOYELLE)

      # digrammes de consonnes
      if DIGRAPHES_CONSONNES[two] &&
         (head[0] == DIGRAPHES_CONSONNES[two] ||
          (DIGRAPHES_ALT[two] && head[0] == DIGRAPHES_ALT[two]))
        out << [head, false]
        self.cursor += 1
        # espeak-ng peut rendre ɲ par n+j (éteignent -> etɛnj...)
        if two == 'gn' && head[0] == 'n' && segs[cursor] &&
           segs[cursor][0] == 'j'
          out << [segs[cursor], false]
          self.cursor += 1
        end
        self.i += 2
        self.prev_cons = two
        return true
      end

      if ch.match?(LETTRE_VOYELLE)
        step_vowel(ch, head, head_vowel)
      else
        step_consonant(ch, head, head_vowel)
      end
    end

    # Une lettre voyelle face à la tête de segment courante.
    # -es pluriel non déterminant en mode contemporain : PAS de restauration du
    # schwa de liaison (règle 1.3, pluriels, voir Scansion.plural_es_contemporain?)
    def plural_es_skip?
      Scansion.plural_es_contemporain?(word, dierese, count_mute_e, e_words)
    end

    # Une lettre voyelle face à la tête de segment courante. Chaque règle
    # renvoie true si elle s'applique (lettre consommée), nil sinon ; elles
    # sont essayées dans l'ordre, la première qui s'applique gagne. false :
    # aucune règle ne s'applique, l'alignement du vers échoue.
    def step_vowel(ch, head, head_vowel)
      vowel_plural_es_liaison(ch, head_vowel) ||
        vowel_silent_tail(head, head_vowel) ||
        vowel_mute_u_after_gq(ch) ||
        vowel_elided_final_e(head) ||
        vowel_ent_ending(ch, head) ||
        vowel_softening_e(ch) ||
        vowel_muet_hiatus(ch, head) ||
        vowel_dierese_u(ch, head) ||
        vowel_dierese_ou(ch, head) ||
        vowel_i_synerese(ch, head) ||
        vowel_u_after_liquid_cluster(ch, head) ||
        vowel_nucleus(ch, head, head_vowel) ||
        vowel_after_y_glide(head) ||
        vowel_glide(ch, head) ||
        vowel_e(ch, head) ||
        vowel_digraph_second_letter ||
        vowel_silent_initial ||
        false
    end

    # pluriel en -es devant un mot à initiale vocalique : le e muet est
    # PRONONCÉ avec liaison du s (« nouvelles amours » -> nu-vɛ-lə-za-muʁ)
    def vowel_plural_es_liaison(ch, head_vowel)
      return unless ch == 'e' && word[i..].to_s == 'es' && next_vowel_initial &&
                    !head_vowel && Scansion.plural_mute_e?(word) &&
                    !plural_es_skip?

      out << [SCHWA, true]
      self.i += 1
      self.prev_vowel_phone = true
      true
    end

    # une lettre voyelle qui amorce une terminaison muette de plusieurs
    # lettres devant un phone consonne n'est pas prononcée du tout
    # (boeufs -> bø, le « ufs » est muet ; les terminaisons d'une seule
    # lettre, comme le u de « tu », sont laissées à la branche glide)
    def vowel_silent_tail(head, head_vowel)
      return unless !head_vowel && !head.match?(PHONEME_GLIDE) &&
                    word[i..].to_s.length >= 2 &&
                    Scansion.silent_tail_from?(word, i) &&
                    !word[i..].to_s.end_with?('x') && # le x de -aux/-eux peut faire liaison (beaux yeux)
                    !Scansion.ent_tail?(word, i) # -ent a sa propre règle

      # pluriel en -es devant une voyelle : le e muet est prononcé avec
      # liaison du s (« nouvelles amours » -> nu-vɛ-lə-za-muʁ), sauf en mode
      # contemporain pour les non-déterminants (règle 1.3, pluriels)
      if word[i..].to_s == 'es' && next_vowel_initial &&
         Scansion.plural_mute_e?(word) &&
         !plural_es_skip?
        out << [SCHWA, true]
      end
      self.i = n
      true
    end

    # u muet après g/q suivi d'une voyelle (guerre, qui)
    def vowel_mute_u_after_gq(ch)
      return unless ch == 'u' && %w[g q].include?(prev_cons) &&
                    Scansion.vowel_letter?(word[i + 1])

      self.i += 1
      self.prev_cons = nil
      true
    end

    # e muet final devant un mot suivant à initiale vocalique : espeak-ng
    # l'a élidé, donc on restaure un schwa SANS consommer la tête de segment
    # (conditions exactes dans elidable_final_e?) ; l'élagage de scansion
    # (compute_scan_line) retire à nouveau ce schwa restauré (élision).
    def vowel_elided_final_e(head)
      return unless Scansion.elidable_final_e?(word, i, head, out, next_vowel_initial, next_word, dierese) &&
                    # mode contemporain : -es pluriel non déterminant sans e de liaison
                    !plural_es_skip?

      out << [SCHWA, true]
      self.i += 1
      true
    end

    # terminaison -ent (chantent, mélangent...) : le e muet avant -nt EST
    # prononcé quand le mot suivant commence par une consonne ou un h
    # aspiré, à l'intérieur d'un vers — MAIS seulement si le e suit une
    # consonne. Après une lettre voyelle, il appartient au groupe voyelle
    # et n'est jamais restauré (-uent, -ient : perpétuent -> pɛʁpety,
    # criaient -> kʁiɛ). On restaure le schwa et on laisse l'élagage de
    # scansion le supprimer devant une voyelle / un h muet / en fin de vers.
    # Devant une voyelle, espeak-ng peut garder la liaison t
    # (peuplent à -> pœplt-a). Une voyelle nasale en tête signifie que le e
    # n'est pas muet (violent -> vjolɑ̃) : on laisse alors la branche voyelle.
    def vowel_ent_ending(ch, head)
      return unless ch == 'e' && Scansion.ent_tail?(word, i) &&
                    head[0] != SCHWA && !head.match?(/̃/)

      if ent_on?
        # -ent prononcé (3e pers. pl.) : on abandonne le t de liaison
        # éventuel et on émet la nasale (celle d'espeak si présente, ɑ̃ sinon)
        self.cursor += 1 if head[0] == 't'
        if segs[cursor] && segs[cursor][0].match?(/̃/)
          out << [segs[cursor], true]
          self.cursor += 1
        else
          out << ['ɑ̃', true]
        end
        self.i = n
      elsif next_vowel_initial && head[0] == 't'
        out << [head, false] # liaison du t
        self.cursor += 1
        self.i = n
      elsif i.positive? && word[i - 1].match?(LETTRE_VOYELLE)
        self.i += 1 # -uent/-ient : le e fait partie du groupe voyelle précédent
      else
        out << [SCHWA, true]
        self.i = n
      end
      true
    end

    # e après un g/c adouci est muet (vengeance -> vɑ̃ʒɑ̃s, le « ge » ne
    # vaut que ʒ ; pages -> paʒ) — quand il est suivi d'une voyelle, ou
    # d'un s/x final après une voyelle (mais c'est garde son e : c initial)
    def vowel_softening_e(ch)
      # (le e final compté d'un -ce/-ge classique ne concerne que le e FINAL :
      # le e interne de vengeance, Georges reste muet)
      # Mais un e qu'espeak-ng a prononcé (douceâtre -> « əa ») garde son ə.
      return unless ch == 'e' && i >= 1 && %w[c g].include?(word[i - 1]) &&
                    !(Scansion.e_muet_tail?(word, i) && Scansion.cluster_re_pronounced?(word, cluster_on?)) &&
                    segs[cursor].to_s[0] != SCHWA &&
                    (Scansion.vowel_letter?(word[i + 1]) ||
                     (i >= 2 && word[i - 2].match?(LETTRE_VOYELLE) &&
                      Scansion.e_muet_tail?(word, i)))

      self.i += 1
      self.prev_vowel_phone = true
      true
    end

    # « muet/muette/muets/muettes » : le « ue » vaut /y.ɛ/ (hiatus), même hors
    # diérèse — mu-ɛ-tə fait 3 syllabes (et non myɛ-tə, 2). On émet le « u »
    # comme noyau /y/ et on laisse le « ɛ » dans le segment courant.
    def vowel_muet_hiatus(ch, head)
      return unless ch == 'u' && word.start_with?('muet') && word[i + 1] == 'e' &&
                    head[0].match?(/[yɥ]/) &&
                    head.each_char.count { |c| c.match?(PHONEME_VOYELLE) } >= 2

      out << ['y', true]
      segs[cursor] = head[1..] # garder le « ɛ », absorber le glide
      self.i += 1
      self.prev_vowel_phone = true
      true
    end

    # DIÉRÈSE du « u » : un « u » suivi d'un « é/è », d'un « eu » (majestueux
    # -> ma-jes-tu-eux), ou d'un « a » final (± s/x), que espeak-ng a rendu
    # par le glide « y/ɥ » compte DOUBLE en vers classique (nuée -> nu-ée,
    # exténuée -> ex-té-nu-ée, majestueux -> ma-jes-tu-eux, et passé simple
    # en -ua : ruas -> ru-as). Limité à ces cas pour ne pas scinder les
    # « ue »/« ua » internes (ruelle -> ʁɥɛl, nuage -> nyaʒ, 1 syllabe).
    # Le glide est absorbé sans être émis : la voyelle restaurée /y/ tient
    # lieu de noyau (nuée -> ny-e), et la suite de la voyelle (le « e » de
    # « é », le « a » de « rua ») reste dans le segment courant.
    # En mode ciblé (dierese_words : re-scan classique, diérèse u du vers
    # contemporain), aussi « u » + a/e/ê interne : suaves -> sy-av,
    # perpétuelle -> pɛʁ-pe-ty-ɛl, puant -> py-ɑ̃.
    # le glide peut aussi être « w » (dénoué -> de-nwe : le « ou » vaut /u/
    # et le « é » qui suit forme hiatus dé-nu-é en vers classique)
    def vowel_dierese_u(ch, head)
      return unless dierese_on? && ch == 'u' &&
                    (word[i + 1].to_s.match?(/[éè]/) ||
                     word[(i + 1)..].to_s.match?(/\Aa(?:[sx])?\z/) ||
                     word[(i + 1)..].to_s.start_with?('eu') ||
                     (dierese_words && word[i + 1].to_s.match?(/[aeê]/))) && # ciblé : suaves, actuel
                    head[0].match?(/[yɥw]/) &&
                    (head.each_char.count { |c| c.match?(PHONEME_VOYELLE) } >= 2 ||
                     (segs[cursor + 1] && segs[cursor + 1][0].match?(PHONEME_VOYELLE)))

      out << [head[0] == 'w' ? 'u' : 'y', true] # voyelle restaurée : diérèse
      absorb_glide(head)
      self.i += 1
      self.prev_vowel_phone = true
      true
    end

    # DIÉRÈSE du « ou » devant « a », « é/è » ou « e » : un « ou » suivi
    # d'une voyelle que espeak-ng a rendu par le glide « w » compte DOUBLE en
    # vers classique (couardise -> cou-ar-dise, joua -> jou-a, dénoué ->
    # dé-nu-é, alouettes -> a-lu-ɛ-tə, jouer -> ʒu-e). Le « ou + e » n'est
    # pas scindé en tête de mot (ouest -> wɛst) ni dans la famille de
    # « fouet » (monosyllabe classique : fouet, fouetté -> fwɛ-te).
    # Le glide « w » est absorbé sans être émis, la voyelle restaurée « u »
    # tient lieu de noyau, et le « a »/« e » reste dans le segment courant.
    def vowel_dierese_ou(ch, head)
      return unless dierese_on? && ch == 'o' && word[i + 1] == 'u' &&
                    (word[i + 2].to_s.match?(/[aéè]/) ||
                     (i.positive? && word[i + 2] == 'e' && !word.downcase.start_with?('fouet')) ||
                     (dierese_words && word[i + 2] == 'i')) && # ou+i ciblé (épanoui)
                    head[0] == 'w' &&
                    (head.length > 1 ||
                     (segs[cursor + 1] && segs[cursor + 1][0].match?(PHONEME_VOYELLE)))

      out << ['u', true] # voyelle restaurée : diérèse (le « ou » vaut u)
      absorb_glide(head)
      self.i += 2 # consommer « o » et « u »
      self.prev_vowel_phone = true
      true
    end

    # Diérèse : le glide en tête de segment est absorbé sans être émis. Il
    # garde le noyau qui le suit dans le même segment (le e de « é », le « a »),
    # ou consomme le segment s'il est isolé (ɥ).
    def absorb_glide(head)
      if head.length > 1
        segs[cursor] = head[1..]
      else
        self.cursor += 1
      end
    end

    # Tête de segment voyelle : la lettre (ou le digramme qu'elle ouvre) en
    # est le noyau.
    # Un e quasi final devant un mot SUIVANT à initiale vocalique ne
    # consomme jamais de segment voyelle : si la tête est une voyelle
    # autre que le schwa, elle appartient au mot suivant — la règle
    # vowel_elided_final_e restaure sans consommer (ou vowel_e le fait,
    # quand la tête est une consonne).
    # Devant un mot à initiale consonantique, une tête voyelle est celle
    # de ce mot (bouquet de -> bu-kɛ) et doit être consommée.
    def vowel_nucleus(ch, head, head_vowel)
      return unless head_vowel &&
                    !Scansion.final_e_before_vowel?(word, i, head, out, next_vowel_initial)

      run = vowel_run(ch, head)
      eat = if run[:digraph] && !run[:boundary_run] && !run[:swallow_run] &&
               (run[:run_vowels] <= run[:digraph] || run[:glide_run])
              consume_whole_run(head)
            else
              consume_part_of_run(head, run[:digraph], run[:run_vowels], run[:boundary_run])
            end
      absorb_closing_nasal(eat, run[:boundary_run])
      self.prev_cons = nil
      self.prev_vowel_phone = true
      true
    end

    # Analyse de la suite voyelle en tête face à la lettre courante.
    # Digramme de voyelles en une syllabe (ou, ai, ui -> yi...) : consommer
    # toute la suite et absorber la deuxième lettre — sauf si la suite
    # chevauche une frontière de mot (ou entendre -> suite « uɑ̃ » : ne
    # garder que 'u'). Un digramme ne se déclenche que si la lettre n'est
    # pas déjà la deuxième lettre d'un digramme précédent (alouettes : ou+e
    # -> le e compte encore).
    # @return [Hash] digraph: (nombre de voyelles du digramme ou nil),
    #   run_vowels:, glide_run:, boundary_run:, swallow_run:
    def vowel_run(ch, head)
      digraph = DIGRAPHE_UN_PHONEME[ch + word[i + 1].to_s]
      run_vowels = head.each_char.count { |c| c.match?(PHONEME_VOYELLE) }
      # supprimé quand la lettre courante est déjà la 2e lettre d'un
      # digramme avec la précédente (alouettes : ou+e -> le e compte
      # encore ; mais yeux : y est le glide j, donc eu EST un digramme)
      # — SAUF si la suite contient 2 voyelles (aiguille -> ɛ-g-yi-j :
      # le « ui » EST ici un digramme à 2 voyelles, contrairement à alouettes)
      digraph = nil if i.positive? &&
                       DIGRAPHE_UN_PHONEME.key?(word[i - 1].to_s + ch) &&
                       run_vowels <= 1
      # la lettre courante est la 2e d'un digramme ET la suite contient
      # 2 voyelles : le digramme est la paire PRÉCÉDENTE (aiguille ->
      # ɛ-g-yi-j, le « ui » = 2 lettres u+i rendues par la suite « yi »)
      if digraph.nil? && i.positive? && run_vowels > 1 &&
         DIGRAPHE_UN_PHONEME.key?(word[i - 1].to_s + ch)
        digraph = DIGRAPHE_UN_PHONEME[word[i - 1].to_s + ch]
      end
      # un digramme dont la suite est une paire glide+voyelle (muette -> yɛ,
      # tuer -> ye) est prononcé comme la suite ENTIÈRE, pas coupée en deux
      glide_run = run_vowels == 2 && head[0].match?(/[ɥyjw]/)
      # un digramme à 2 voyelles (oe -> øo : Noël) dont la suite contient
      # exactement 2 voyelles devant un mot suivant à initiale vocalique
      # est ambigu : la suite peut chevaucher la frontière de mot
      # (boeufs au -> ø+o). Dans ce cas, ne prendre qu'UNE voyelle et
      # laisser le reste au mot suivant.
      boundary_run = next_vowel_initial && digraph.to_i > 1 &&
                     run_vowels == digraph && !glide_run
      # une suite glide+voyelle de 2 noyaux devant un mot suivant à initiale
      # vocalique ne peut pas être avalée entière : la 2e voyelle appartient
      # au mot suivant (étendue où -> « yu » = y de étendue + u de où)
      # — seulement si le mot s'arrête là (rien ou une terminaison muette
      # après ses lettres voyelles) : cruel à, perpétuelle expansion gardent
      # toute la suite « yɛ », le l les sépare du mot suivant
      after = word[i..].to_s[/\A#{LETTRE_VOYELLE.source}+/o].to_s.length + i
      swallow_run = next_vowel_initial && run_vowels > digraph.to_i &&
                    (after == n || Scansion.silent_tail_from?(word, after))
      { digraph: digraph, run_vowels: run_vowels, glide_run: glide_run,
        boundary_run: boundary_run, swallow_run: swallow_run }
    end

    # Le digramme prend toute la suite voyelle. Renvoie le nombre de lettres
    # consommées (2).
    def consume_whole_run(head)
      # lettre muette d'une terminaison APRÈS une suite de voyelles déjà
      # coupée (run_split) devant un mot à initiale vocalique : la voyelle
      # restante appartient au MOT SUIVANT, la lettre ne la consomme pas
      # (« cerveau alors » -> sɛʁ-vo | a-lɔʁ, et non sɛʁ-vo-a | lɔʁ —
      # sinon une frontière de groupe tombe au milieu du mot « alors »)
      if next_vowel_initial && run_split &&
         Scansion.silent_tail_from?(word, i) && head[0].match?(PHONEME_VOYELLE)
        self.run_split = false
        # rien : on avance la lettre sans consommer de segment
      else
        out << [head, false]
        self.cursor += 1
      end
      # la 2e lettre du digramme peut encore être prononcée comme un
      # glide dans son propre segment (ay -> ɛ+j : rayonner -> ʁɛ-jɔn)
      # — seulement en milieu de mot, donc un digramme final (fou, tout)
      # ne vole jamais le glide initial du mot suivant
      if i + 2 < n && word[i + 1] == 'y' && word[i + 2] != 'l' &&
         segs[cursor] && segs[cursor][0].match?(PHONEME_GLIDE)
        out << [segs[cursor], false]
        self.cursor += 1
      end
      2
    end

    # Consommer la part du digramme dans la suite (ou UNE voyelle quand
    # il n'y a pas de digramme) : une suite peut chevaucher une frontière
    # de mot (violent héros -> segment « ɑ̃e » = ɑ̃ + é de héros ;
    # nuit est -> segment « yiɛ » = yi de nuit + ɛ de est). Renvoie le
    # nombre de lettres consommées.
    def consume_part_of_run(head, digraph, run_vowels, boundary_run)
      take = digraph ? [run_vowels, digraph].min : 1
      take = 1 if boundary_run
      units = head.scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/)
      consumed = units.first(take).join
      rest = head[consumed.length..].to_s
      # espeak-ng fait parfois écho à la 2e lettre du digramme
      # (pays -> p-ɛ-i, paysage -> p-ɛ-i-zaʒ) : on avale cet écho quand
      # le mot se termine juste après le digramme, ou en milieu de mot
      # avant une consonne (mais ou entendre garde la voyelle du mot
      # suivant : mot suivant à initiale vocalique)
      # « ay » + i n'est pas un écho (pays -> pe-i : voir ay_vowel_i?)
      if digraph && !ay_vowel_i?(rest) && rest.length == 1 && rest.match?(PHONEME_VOYELLE) &&
         (word[(i + 2)..].to_s.match?(/\A(?:s|x)?\z/) ||
          (!Scansion.vowel_letter?(word[i + 2]) && word[i + 2])) &&
         !next_vowel_initial
        rest = ''
      end
      if rest.empty?
        out << [head, false]
        self.cursor += 1
      else
        out << [consumed, false]
        segs[cursor] = rest
        self.run_split = true
        return 1 if ay_vowel_i?(rest)
      end
      digraph ? 2 : 1
    end

    # Avance de +eat+ lettres, en absorbant un n/m fermé, éventuellement à
    # travers un digramme de voyelles (maintenant : a+i+n -> ɛ̃) — mais pas
    # le e muet de -ent.
    def absorb_closing_nasal(eat, boundary_run)
      absorbed_nasal = false
      j = i + eat
      nxt = segs[cursor].to_s[0]
      if word[j].to_s.match?(/[nm]/) &&
         !Scansion.vowel_letter?(word[j + 1]) &&
         !(nxt == word[j] && %w[n m].include?(nxt)) # hymne : le phone m est encore en attente
        eat = j - i + 1
        absorbed_nasal = true
      end
      self.i += eat
      # quand une suite chevauchant une frontière a été coupée
      # (boeufs au -> ø+o), les lettres restantes après le digramme peuvent
      # former une terminaison muette (boeufs -> bø, le « ufs » est muet)
      self.i = n if boundary_run && Scansion.silent_tail_from?(word, i)
      # liaison de ce n/m devant une voyelle (un art -> œ̃naʁt)
      # — seulement quand le nasal est la dernière lettre du mot, pas une
      # lettre interne (montmartre ne doit pas faire liaison avec son propre m)
      return unless absorbed_nasal && next_vowel_initial && j == n - 1 &&
                    segs[cursor] && segs[cursor][0].match?(/[nm]/)

      out << [segs[cursor], false]
      self.cursor += 1
    end

    # glide devant une voyelle (vieux, huit, oi...)
    def vowel_glide(ch, head)
      return unless head.match?(PHONEME_GLIDE) &&
                    (%w[i u o y].include?(ch) ||
                     (ch == 'a' && i.positive? && word[i - 1].match?(LETTRE_VOYELLE)) ||
                     # e de eu/ei rendu comme un glide (joyeuse -> ʒwa-jøz)
                     (ch == 'e' && DIGRAPHE_UN_PHONEME.key?("e#{word[i + 1]}")))

      glide_dierese_i(ch)
      out << [head, false]
      self.cursor += 1
      self.i += 1
      skip_glide_letters(ch)
      glide_nucleus
      self.prev_cons = nil
      self.prev_vowel_phone = false
      true
    end

    # DIÉRÈSE : un « i » devant une voyelle pleine qu'espeak-ng a rendu
    # comme un glide compte pour DEUX syllabes en vers (lion -> li-jɔ̃,
    # violent -> vi-jɔ-lɑ̃, dieu -> di-jø) — sauf « hier » [jɛʁ]
    def glide_dierese_i(ch)
      return unless dierese_on? && ch == 'i' && word != 'hier' &&
                    word[i + 1].to_s.match?(/[aàâäeéèêoôöœu]/) &&
                    segs[cursor + 1] && segs[cursor + 1][0].match?(PHONEME_VOYELLE)

      out << ['i', true] # voyelle restaurée : diérèse
    end

    # Lettres absorbées par le glide après son émission.
    def skip_glide_letters(ch)
      # -il/-ill fait partie du glide (œil, soleil, jaillisse...) ;
      # idem pour une voyelle avalée quand aucun phone voyelle ne suit
      # (feuilles)
      self.i += 1 while word[i] == 'l' ||
                        (Scansion.vowel_letter?(word[i]) && word[i] != 'e' &&
                         !(segs[cursor] && segs[cursor][0].match?(PHONEME_VOYELLE)))
      # « ou » rendu par le glide w devant un e non final (mouette -> m-w-ɛ-t,
      # ouest, jouer) : le « u » appartient au glide et la voyelle qui suit
      # est celle du e — sinon le u la prend et le e restaure un schwa
      # (mwɛ-ət)
      return unless ch == 'o' && word[i] == 'u' && word[i + 1] == 'e' &&
                    !Scansion.e_muet_tail?(word, i + 1) &&
                    segs[cursor] && segs[cursor][0].match?(PHONEME_VOYELLE)

      self.i += 1
    end

    # un segment voyelle juste après le glide, en milieu de mot, est le
    # noyau de la lettre courante (a -> j+a : effroyable, voyage)
    # — mais jamais une voyelle NASALE : elle appartient à un n/m suivant
    # (voyant -> vwa-jɑ̃-t, pas vwa-ja-nt)
    def glide_nucleus
      return unless i < n && segs[cursor] && segs[cursor][0].match?(PHONEME_VOYELLE) &&
                    !segs[cursor].match?(/̃/) &&
                    word[i] != 'l' && !word[i].match?(LETTRE_VOYELLE)

      out << [segs[cursor], false]
      self.cursor += 1
    end

    # Un « e » face à une tête consonne : muet dans les cas ci-dessous,
    # sinon c'est ici que l'e muet est restauré (schwa).
    def vowel_e(ch, head)
      return unless ch == 'e'

      e_final_after_vowel || e_after_cr_cluster || e_after_y_glide(head) ||
        e_plural_es_skipped || e_before_vowel_letter(head) || restore_schwa
    end

    # le e FINAL après une lettre voyelle appartient au groupe voyelle
    # et n'est jamais compté (gravée -> gʁav, suivie -> syi-vi) ; un e
    # interne avant une consonne est compté (alouettes -> a-lou-e-tte)
    def e_final_after_vowel
      return unless i.positive? && word[i - 1].match?(LETTRE_VOYELLE) &&
                    Scansion.e_muet_tail?(word, i) &&
                    !Scansion.cluster_re_pronounced?(word, cluster_on?) &&
                    !Scansion.re_e_kept_before?(word, next_word, cluster_on?)

      silent_e
    end

    # e muet après un cluster -Cr- est MUET même devant une consonne :
    # sombre -> sɔ̃bʁ, nombre -> nɔ̃bʁ, mettre -> mɛtʁ, fièvre -> fjɛvʁ
    # (mais tables -> tablə : le -l- est conservé).
    # SAUF les exceptions EXCEPTIONS_E_PRONONCE (voir cr_e_pronounced?) et,
    # en contexte classique (dierese), les mots en -Cre dont le e final
    # est compté (voir cluster_re_pronounced? : notre -> no-tʁə) :
    # on laisse alors passer à la restauration normale (restore_schwa).
    def e_after_cr_cluster
      return unless i >= 2 && word[i - 1] == 'r' &&
                    !word[i - 2].match?(LETTRE_VOYELLE) &&
                    Scansion.e_muet_tail?(word, i) &&
                    !Scansion.cr_e_pronounced?(word) &&
                    !Scansion.cluster_re_pronounced?(word, cluster_on?) &&
                    !Scansion.re_e_kept_before?(word, next_word, cluster_on?)

      silent_e
    end

    # e après un y prononcé comme glide (appuyer -> a-p-yi-j-e) : le « j »
    # et la voyelle qui suivent appartiennent à ce « e » (le r final reste
    # muet) — sinon le « j » bloquerait l'alignement du mot suivant
    def e_after_y_glide(head)
      return unless head[0] == 'j' && i.positive? && word[i - 1] == 'y'

      out << [head, false]
      self.cursor += 1
      if segs[cursor] && segs[cursor][0].match?(PHONEME_VOYELLE)
        out << [segs[cursor], false]
        self.cursor += 1
      end
      silent_e
    end

    # -es pluriel non déterminant en mode contemporain : pas de restauration
    # (règle 1.3, pluriels : « jambes ouvertes » -> ʒɑ̃b-zuvɛʁt, sans schwa
    # de liaison) — sauf un e que re_e_kept_before? garde (autres
    # professeurs -> o-tʁə-pʁo-fɛ-sœʁ)
    def e_plural_es_skipped
      return unless word[i..].to_s == 'es' && plural_es_skip? &&
                    !Scansion.re_e_kept_before?(word, next_word, cluster_on?)

      silent_e
    end

    # e muet : restauration du schwa
    def restore_schwa
      out << [SCHWA, true]
      silent_e
    end

    # avance d'une lettre après un e (restauré ou muet)
    def silent_e
      self.i += 1
      self.prev_vowel_phone = true
      true
    end

    # deuxième lettre d'un digramme de voyelles (ai, au, ou, ui, eu...) :
    # un phone pour deux lettres, absorbée en silence ; aussi la voyelle
    # d'un mot à h muet après élision (l'homme -> lɔm)
    def vowel_digraph_second_letter
      return unless i.positive? && (word[i - 1].match?(LETTRE_VOYELLE) || word[i - 1] == 'h')

      self.i += 1
      self.prev_cons = nil
      self.prev_vowel_phone = true
      true
    end

    # voyelle initiale muette (alors -> lɔʁ)
    def vowel_silent_initial
      return unless i.zero?

      self.i += 1
      self.prev_cons = nil
      self.prev_vowel_phone = false
      true
    end

    # Une lettre consonne face à la tête de segment courante. Même contrat
    # que step_vowel : règles essayées dans l'ordre, true / nil, false si
    # aucune ne s'applique.
    def step_consonant(ch, head, head_vowel)
      self.prev_vowel_phone = false
      exp = expected_phone(ch, head)
      consonant_silent_sc(ch) ||
        consonant_sch(ch, head) ||
        consonant_silent_h(ch, head, exp) ||
        consonant_tail_before_next_onset(head) ||
        consonant_silent_in_cluster(ch, head) ||
        consonant_silent_letter(ch, head) ||
        consonant_silent_l_before_s(ch, head) ||
        consonant_x(ch, head) ||
        consonant_ll_glide(ch, head) ||
        consonant_initial_t_in_liaison(ch, head, head_vowel) ||
        consonant_nasal_onset_of_next(ch, head, exp) ||
        consonant_double_before_same_onset(ch, head) ||
        consonant_match(ch, head, exp) ||
        consonant_final_liaison(ch, head) ||
        consonant_st_x_liaison(ch, head) ||
        consonant_r_liaison(ch, head) ||
        consonant_fragment_run(head) ||
        consonant_nasal_vowel(ch, head) ||
        consonant_silent_tail ||
        consonant_double(ch) ||
        false
    end

    # Phone consonne attendu pour la lettre courante (nil : lettre muette).
    def expected_phone(ch, head)
      exp = Scansion.expected_consonant(ch, word[i + 1].to_s)
      # s intervocalique sonorisé en z (gueuse, désormais... ; aussi devant
      # un h muet : déshonneur -> de-zɔ-nœʁ)
      exp = 'z' if ch == 's' && i.positive? &&
                   word[i - 1].match?(LETTRE_VOYELLE) &&
                   (Scansion.vowel_letter?(word[i + 1]) || word[i + 1] == 'h')
      # s initial sonorisé en z devant une consonne voisée quand espeak-ng
      # l'a fait (sveltesse -> zvɛltɛs)
      exp = 'z' if ch == 's' && i.zero? && head[0] == 'z'
      # s sonorisé en z au contact d'une consonne voisée, quand espeak-ng
      # l'a fait (disgrâce, Lesbos, desdites, disjointes, subsiste, transi)
      exp = 'z' if ch == 's' && head[0] == 'z' &&
                   (word[i + 1].to_s.match?(/[bdgjvmnlr]/) || (i.positive? && word[i - 1].match?(/[bn]/)))
      # le mot c' devant une voyelle -> s (c'est, c'était...)
      exp = 's' if ch == 'c' && word == 'c' && next_vowel_initial
      # -tion/-tieux -> sjon (dilatation, captieux), mais question -> kɛstjɔ̃
      # et -tié/-tier gardent leur t (pitié -> pitje, sentier -> sɑ̃tje) :
      # ne se déclenche que si espeak-ng a réellement supprimé le t pour un s
      exp = 's' if ch == 't' && word[i + 1] == 'i' &&
                   Scansion.vowel_letter?(word[i + 2]) &&
                   word[i - 1] != 's' && head[0] == 's'
      # second(e) se prononce avec un g dur (seconde -> səgɔ̃d)
      exp = 'g' if ch == 'c' && word.start_with?('second')
      exp
    end

    # c muet dans sc- devant une voyelle douce (scellé -> sɛle, scintille)
    def consonant_silent_sc(ch)
      return unless ch == 'c' && i.positive? && word[i - 1] == 's' &&
                    VOYELLES_ADOUCISSANTES.include?(word[i + 1].to_s)

      self.i += 1
      true
    end

    # lettre sans phone attendu : h muet (x traité plus bas)
    def consonant_silent_h(ch, head, exp)
      return unless exp.nil? && ch != 'x'

      if ch == 'h' && head[0] == 'h'
        # h qu'espeak-ng a réellement prononcé (hier -> hiəʁ)
        out << [head, false]
        self.cursor += 1
      end
      self.i += 1
      self.prev_cons = 'h'
      true
    end

    # consonne muette dans un groupe :
    #  - g après n devant une consonne (longtemps -> lɔ̃tɑ̃)
    #  - p après m (compte -> kɔ̃t)
    #  - p devant t (sept -> sɛt)
    #  - t devant m (montmartre -> mɔ̃-maʁ-tʁ)
    #  - r devant l quand espeak l'a supprimé (waterloo -> wɔ-tə-lu)
    def consonant_silent_in_cluster(ch, head)
      silent = (ch == 'g' && i.positive? && word[i - 1] == 'n' && !%w[ɲ n g ʒ].include?(head[0])) ||

               (ch == 'p' && i.positive? && word[i - 1] == 'm' && head[0] != 'p') ||
               (ch == 'p' && word[i + 1] == 't' && head[0] == 't') ||
               (ch == 't' && word[i + 1] == 'm' && head[0] != 't') ||
               (ch == 'r' && word[i + 1] == 'l' && head[0] == 'l')
      return unless silent

      self.i += 1
      true
    end

    # l muet devant un s final que espeak A bien sonorisé
    # (fils -> fis, mais ils -> il)
    def consonant_silent_l_before_s(ch, head)
      return unless ch == 'l' && word[i + 1] == 's' && i + 2 == n && head[0] == 's'

      out << [head, false]
      self.cursor += 1
      self.i = n
      self.prev_cons = 's'
      true
    end

    # x -> ks (k + s éventuel) ; six, dix, existe -> gz...
    def consonant_x(ch, head)
      return unless ch == 'x' && (head[0] == 'k' || %w[s z g].include?(head[0]))

      out << [head, false]
      self.cursor += 1
      second = { 'k' => 's', 'g' => 'z' }[head[0]]
      if second && segs[cursor] && segs[cursor][0] == second
        out << [segs[cursor], false]
        self.cursor += 1
      end
      self.i += 1
      true
    end

    # -ll- après une voyelle se rend par j (aiguille -> ɛgij)
    def consonant_ll_glide(ch, head)
      return unless ch == 'l' && i.positive? && word[i - 1].match?(LETTRE_VOYELLE) &&
                    head[0] == 'j'

      out << [head, false]
      self.cursor += 1
      self.i += 1 while word[i] == 'l'
      self.prev_cons = 'l'
      true
    end

    # t initial fondu dans la liaison du mot précédent
    # (et toi -> etwa : le t est celui de et)
    def consonant_initial_t_in_liaison(ch, head, head_vowel)
      return unless i.zero? && ch == 't' && head[0] != 't' &&
                    (head_vowel || head.match?(PHONEME_GLIDE))

      self.i += 1
      true
    end

    # la tête est le phone attendu (aussi wagon -> vagɔ̃, et dévoisement
    # final : Austerlitz -> ...lits)
    def consonant_match(ch, head, exp)
      return unless head[0] == exp || (ch == 'w' && head[0] == 'v') ||
                    (i == n - 1 && ASSOURDISSEMENT_FINAL[ch] == head[0])

      out << [head, false]
      self.cursor += 1
      self.i += 1
      self.prev_cons = ch
      true
    end

    # liaison d'une consonne finale devant une voyelle (les amis -> lɛzami,
    # fronts étoilés -> fʁɔ̃zetwal, quand il -> kɑ̃til, grand ami, neuf ans
    # -> nœvɑ̃...)
    # pluriel en -es : le e muet est prononcé avant la liaison
    # (« nouvelles amours » -> nu-vɛ-lə-za-muʁ) — sauf en mode
    # contemporain pour les non-déterminants (règle 1.3, pluriels)
    def consonant_final_liaison(ch, head)
      return unless next_vowel_initial && word[i..].to_s.match?(/[sdzgbf]\z/) &&
                    head[0] == LIAISON_FINALE[word[i..][-1].to_s]

      out << [SCHWA, true] if word[i..].to_s.end_with?('es') &&
                              Scansion.plural_mute_e?(word) &&
                              !plural_es_skip?
      out << [head, false]
      self.cursor += 1
      self.i = n
      self.prev_cons = ch
      true
    end

    # liaison d'un -st / -x final devant une voyelle (est autre -> ɛtotʁ)
    def consonant_st_x_liaison(ch, head)
      return unless next_vowel_initial && word[i..].to_s.match?(/\A(?:n?sts?|x)\z/) &&
                    head[0] == 't'

      out << [head, false]
      self.cursor += 1
      self.i = n
      self.prev_cons = ch
      true
    end

    # liaison r supprimée par espeak-ng (qu'amer aucun -> ka-meʁ-o)
    def consonant_r_liaison(ch, head)
      return unless i == n - 1 && ch == 'r' && next_vowel_initial && head[0] != 'ʁ'

      out << ['ʁ', true]
      self.i += 1
      true
    end

    # le reste de la suite voyelle appartient au mot précédent
    # (fragment d'apostrophe : c' est -> se|ɛ) : on l'émet ici pour que
    # le curseur avance au-delà de la suite et que la terminaison muette
    # puisse correspondre
    def consonant_fragment_run(head)
      return unless prev_fragment && run_split && word[i..].to_s.size >= 2 &&
                    head[0].match?(PHONEME_VOYELLE) &&
                    Scansion.silent_tail_from?(word, i) &&
                    segs[cursor + 1] &&
                    !segs[cursor + 1][0].match?(PHONEME_VOYELLE) &&
                    Scansion.expected_consonant(word[i..][-1], nil) == segs[cursor + 1][0]

      out << [head, false]
      self.cursor += 1
      self.prev_vowel_phone = true
      true
    end

    # n/m fermé par une terminaison muette, rendu comme une voyelle nasale
    # (soyons -> swa-jɔ̃, le s final est muet). Avancer seulement après la
    # lettre nasale : un -t final devant un mot à initiale vocalique est une
    # liaison et doit encore être consommé (voyant à -> vwa-jɑ̃-ta).
    # Si la suite nasale contient une voyelle de plus et que le mot suivant
    # commence par une voyelle, cette voyelle appartient au mot suivant
    # (comment il -> « ɑ̃i » = ɑ̃ de comment + i de il) : on ne garde que la
    # nasale et on laisse le reste dans le segment courant.
    def consonant_nasal_vowel(ch, head)
      # n/m fermant : fin de mot muette (NB : depuis i+1, pas i — soyons,
      # diligently...) ou consonne (croyance, prévoyante : -oyan- -> waj-ɑ̃)
      # une nasale s'écrit voyelle + n/m : le 2e m de « comment » n'en ferme
      # pas (sinon « ent » restait seul et restaurait un ə : kɔ-mɑ̃-ə)
      return unless %w[n m].include?(ch) && head.match?(/̃/) &&
                    head[0].match?(/[ɑɛɔœ]/) && i.positive? && Scansion.vowel_letter?(word[i - 1]) &&
                    (word[(i + 1)..].to_s.match?(FINALES_MUETTES) ||
                     (word[i + 1] && !Scansion.vowel_letter?(word[i + 1]) && word[i + 1] != 'h'))

      units = head.scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/)
      if next_vowel_initial && units.size > 1
        out << [units.first, false]
        segs[cursor] = units[1..].join
        self.run_split = true
        self.i = n
      else
        out << [head, false]
        self.cursor += 1
        self.i += 1
      end
      true
    end

    # terminaison muette quel que soit le segment suivant (et, tables,
    # dont, fronts, coups...) : les lettres restantes ne sont pas prononcées
    def consonant_silent_tail
      return unless Scansion.silent_tail_from?(word, i)

      self.i = n
      true
    end

    # consonne redoublée prononcée une seule fois (belle, bonne, mettra...)
    def consonant_double(ch)
      return unless i.positive? && word[i - 1] == ch

      self.i += 1
      self.prev_cons = ch
      true
    end
  end

  class << self
    # -- petits prédicats sur les lettres (partagés avec Aligner) ------

    def vowel_letter?(ch) = ch.to_s.match?(LETTRE_VOYELLE)

    def silent_tail_from?(word, i)
      word[i..].to_s.match?(FINALES_MUETTES) || (word[i..].to_s.match?(/\Als?\z/) && L_FINAL_MUET.include?(word))
    end

    def e_muet_tail?(word, i) = word[(i + 1)..].to_s.match?(FINALE_E_MUET)
    def ent_tail?(word, i) = word[(i + 1)..].to_s.match?(FINALE_ENT)

    # Forme courte : word[i] est un e muet quasi final devant un mot suivant
    # à initiale vocalique, la tête n'est pas un schwa prononcé, et le mot a
    # déjà une voyelle à lui. Sert à empêcher un tel e de consommer le segment
    # voyelle de tête (la voyelle appartient au mot suivant).
    # Le e de « -et(s) » (stylet, poignet, remet) n'est pas muet : le ɛ en
    # tête est le sien (remet à -> ʁəmɛ-ta), même quand espeak-ng l'a fondu
    # avec la voyelle du mot suivant en une seule suite (stylet infondable
    # -> « ɛɛ̃ »).
    def final_e_before_vowel?(word, i, head, out, next_vowel_initial)
      word[i] == 'e' && next_vowel_initial && head[0] != SCHWA &&
        e_muet_tail?(word, i) &&
        # e après une lettre voyelle devant la consonne de liaison
        # (philosophies orientales -> fi-zo) : jamais prononcé — sauf après
        # gu/qu, où le u est muet (langues anciennes)
        !(i.positive? && vowel_letter?(word[i - 1]) && !word[0...i].end_with?('gu', 'qu') &&
          !head[0].match?(PHONEME_VOYELLE)) &&
        out.any? { |ph, _| ph[0].match?(PHONEME_VOYELLE) } &&
        !(word[(i + 1)..].to_s.match?(/\Ats?\z/) && head[0].match?(/[eɛ]/))
    end

    # Forme longue (ajoute la garde du « e oral ») : le e muet est vraiment
    # élidé par espeak-ng parce que le mot suivant est à initiale vocalique,
    # donc on restaure un schwa ici (l'élagage de scansion le retire ensuite).
    # PAS une élision quand la tête est un e/ɛ ORAL que le mot suivant ne peut
    # pas produire : c'est la voyelle propre de ce mot (remet à -> ʁəmɛta) ;
    # un ɛ̃ nasal appartient au mot suivant (encore informe -> ...kɔʁɛ̃f...).
    # PAS non plus une élision pour les mots en -Cr- à e muet (sombre,
    # mettre) : la branche -Cr- de step_vowel (e_after_cr_cluster) décide
    # seule de leur e — muet, ou prononcé devant r, une labiale ou un h
    # aspiré (sombre héros -> sɔ̃-bʁə-e-ʁo, voir re_e_kept_before?) ;
    # EXCEPTIONS_E_PRONONCE (voir cr_e_pronounced?) est exempté.
    def elidable_final_e?(word, i, head, out, next_vowel_initial, next_word, dierese = false)
      return false unless final_e_before_vowel?(word, i, head, out, next_vowel_initial)
      return false if next_word && y_glide?(next_word) # pas d'élision devant /j/
      # un e FINAL en -Cr- (sombre, mettre — terminaison vide/x, PAS avant un
      # s muet) n'est jamais restauré comme élision : la branche -Cr- de
      # step_vowel s'en charge (muet, ou prononcé devant r/labiale/h aspiré). Les mots en -es (propres airs ->
      # pʁɔ-pʁə-zɛʁ) gardent leur e via la règle 1.3. EXCEPTIONS_E_PRONONCE
      # (voir cr_e_pronounced?) exempté.
      return false if cr_mute_final_e?(word, i, dierese)
      return false if %w[e ɛ].include?(head[0]) && !head.match?(/̃/) &&
                      next_word.to_s.match?(INITIALE_VOYELLE)

      true
    end

    # EXCEPTIONS_E_PRONONCE avec tolérance pour le pluriel en -s/-x (astres, hydres,
    # tonnerres, maîtres…)
    # e muet + s/x final (pluriel : « âmes », « nouvelles », « tables ») :
    # devant un mot à initiale vocalique, le e est PRONONCÉ avec liaison
    # du s (« âmes hautaines » -> â-mə-zɔ-tɛn) — l'élagage ne le retire pas.
    def plural_mute_e?(word)
      w = word.to_s.downcase
      return false unless w.match?(/e[sx]\z/)

      stem = w[0...-2]
      l = stem[-1].to_s
      l.match?(/[bcdfghjklmnpqrstvwxz]/) || stem.end_with?('qu', 'gu')
    end

    # Lecture de base du mode contemporain (scan_line) : le -es pluriel d'un
    # nom/adjectif ne garde PAS son e de liaison devant une voyelle
    # (« jambes ouvertes » -> ʒɑ̃b-zu-vɛʁt) — sauf déterminants (« les yeux »
    # -> le-zjø, PLURAL_ES_DETS) ; la règle 1.2 b peut l'ajouter ensuite.
    def plural_es_contemporain?(word, dierese, count_mute_e, e_words = nil)
      !dierese && !count_mute_e && plural_mute_e?(word) &&
        !PLURAL_ES_DETS.include?(word.to_s.downcase) && !cr_e_pronounced?(word) &&
        !(e_words && e_words.include?(word.to_s.downcase))
    end

    def cr_e_pronounced?(word)
      EXCEPTIONS_E_PRONONCE.any? { |w| word == w || ["#{w}s", "#{w}x"].include?(word) }
    end

    # « e fixe » des monosyllabes grammaticaux (le, de, me, te, se, que, ne,
    # je, ce) : schwa stable, jamais élidé devant une consonne.
    def stable_schwa?(word)
      SCHWA_STABLE.include?(word.to_s.downcase)
    end

    # En contexte classique (dierese actif), le e final d'un mot en -Cre
    # (consonne + r + e : notre, vivre, âpre, spectre, meurtre, centre,
    # pauvre, ivre, ombre, sombre, décembre…) est COMPTÉ — no-tre, vi-vre,
    # â-pʁə, mœʁ-tʁə… La règle 1.7 (e muet après -Cr- jamais compté) est une
    # règle de prononciation moderne : elle ne s'applique qu'en mode
    # contemporain (mode: :contemporain).
    # En contexte classique, le e final de tout mot en -re est COMPTÉ
    # (notre -> no-tʁə, vivre -> vi-vʁə, mais aussi -ère/-oire/-ire :
    # mère -> mè-re, chère -> chè-re, gloire -> gloi-re, terre -> ter-re…).
    # `on` = false en mode contemporain, true sinon (ou ciblage cluster_words).
    def cluster_re_pronounced?(word, on)
      w = word.sub(/s\z/, '') # tolérance pour le pluriel en -s (pauvres, gloires…)
      on && (w.end_with?('re') || w.match?(/[cgq]u?e\z/))
    end

    # Règle 1.7 b, exceptions : en mode contemporain (on == false), le e final
    # d'un mot en -re/-que/-gue reste PRONONCÉ quand le mot suivant commence
    # - par une consonne, pour un vrai -Cre (consonne obstruante + r + e) :
    #   le e tombé, trois consonnes se toucheraient (« sombre nuit » ->
    #   sɔ̃-bʁə-nɥi, « votre destin » -> vo-tʁə-dɛs-tɛ̃) ;
    # - par « r », après -rr- (« terre rouge » -> tɛ-ʁə-ʁuʒ ; mais « écriture
    #   ramène » -> kʁi-tyʁ-ʁa-mɛn) ;
    # - par une labiale (p b f v m), pour tout -re/-que/-gue (pas -ce/-ge) :
    #   pas de cluster ʁ/k/g + labiale (« pure merveille » -> py-ʁə-mɛʁ-vɛj,
    #   « vague pâle » -> va-gə-pal) ;
    # - par un h aspiré, qui interdit élision et enchaînement (« sombre
    #   héros » -> sɔ̃-bʁə-e-ʁo, règle 1.8).
    # Jamais devant une voyelle (élision), ni devant une pause (+paused+) :
    # « sombre, la nuit » -> sɔ̃bʁ-la-nɥi, « noires, mornes » -> nwaʁ-mɔʁn.
    def re_e_kept_before?(word, next_word, on, paused: false)
      return false if on || paused || next_word.nil?
      return false unless cluster_re_pronounced?(word, true)

      nw = next_word.to_s
      w = word.sub(/s\z/, '')
      return true if h_aspiré?(nw) || (!vowel_initial?(nw) && w.match?(/[bcdfgkptv]re\z/))
      return true if nw.match?(/\A[pbfvm]/i) && w.match?(/(?:re|[gq]ue)\z/)

      nw.match?(/\Ar/i) && w.end_with?('rre')
    end

    # word[i] est un e strictement final (terminaison vide ou x) après un
    # cluster -Cr- dont le e est muet (sombre -> sɔ̃bʁ, mettre -> mɛtʁ) —
    # SAUF EXCEPTIONS_E_PRONONCE (astre -> as-tʁə, entendre -> ɑ̃-tɑ̃-dʁə, …) et,
    # en contexte classique, sauf les mots en -Cre comptés
    # (voir cluster_re_pronounced? : notre -> no-tʁə en vers classique).
    def cr_mute_final_e?(word, i, dierese = false)
      i >= 2 && word[i - 1] == 'r' && !word[i - 2].match?(LETTRE_VOYELLE) &&
        word[(i + 1)..].to_s.match?(/\A(?:x)?\z/) && !cr_e_pronounced?(word) &&
        !cluster_re_pronounced?(word, dierese)
    end

    # -- phonétisation -------------------------------------------------

    # Le backend FFI, fourni par le gem phonemizer_ffi (dépendance du gem
    # scansion) : même API Phonemizer.phonemize, mais en processus, appelant
    # libespeak-ng directement. Mémoïsé comme indisponible après le premier
    # échec (gem ffi ou libespeak-ng manquants) pour ne pas retenter toute la
    # chaîne de repli à chaque mot.
    def phonemizer_ffi(line)
      return nil if @ffi_unavailable

      require 'phonemizer_ffi'
      # marqueurs de langue gardés (clean_ipa les retire) : espeak les compte
      Phonemizer.phonemize(line, language: 'fr', language_switch: :keep)
    rescue StandardError, LoadError
      @ffi_unavailable = true
      nil
    end

    # L'API du gem phonemizer.
    def phonemizer_gem(line)
      require 'phonemizer'
      begin
        Phonemizer.phonemize(line, language: 'fr')
      rescue ArgumentError, NoMethodError
        Phonemizer.phonemize(line, 'fr')
      end
    rescue StandardError, LoadError
      nil
    end

    def cli_phonemize_safe(line)
      cli_phonemize(line)
    rescue StandardError
      nil
    end

    # espeak-ng directement (dernier recours).
    def espeak_ng(line)
      Open3.capture3('espeak-ng', '-q', '--ipa', '-v', 'fr',
                     stdin_data: line)[0]
    end

    # L'exécutable `phonemize` fourni par le gem phonemizer.
    # Les flags exacts du CLI peuvent varier, donc on essaie les formes
    # plausibles à tour de rôle.
    def cli_phonemize(line)
      [['--lang', 'fr'], ['-l', 'fr'], []].each do |flags|
        out, _err, status = Open3.capture3('phonemize', *flags, stdin_data: line)
        return out if status.success? && !out.strip.empty?
      end
      raise "la commande `phonemize` n'a pas fonctionné"
    end

    # Nettoie le flux IPA brut : supprime les marqueurs de changement de langue
    # d'espeak-ng « (en) »/« (fr) » EN ENTIER — ne retirer que les parenthèses
    # laisserait des segments parasites « en »/« fr » qui cassent l'alignement
    # (qu'hier -> (en)kwhˈiə(fr)). Puis supprime espaces, accents de stress,
    # marques de liaison ET ponctuation : espeak-ng garde « , » (et parfois
    # « . ») dans le flux IPA, alors que words_of() la supprime, donc un
    # segment « , » parasite casserait l'alignement. Supprime aussi les
    # caractères de largeur nulle/BOM, normalise U+0261 en g ASCII, et
    # « dé-anglicise » l'API anglaise d'espeak (ɹ→ʁ, θ→t, ð→d, ɪ→i, ʌ→a,
    # æ→a, ɒ→ɔ : rythme, macbeth, punch).
    def clean_ipa(raw)
      raw.to_s.gsub(/\([a-z]{2,3}\)/i, '')
         .gsub(/[\uFEFF\u200B-\u200D\u00AD]/, '')
         .gsub(/[\sˈˌːˑ[[:punct:]]]/, '') # " ( ) _ | ‿ sont dans [[:punct:]]
         .tr('ɡɹθðɪʌæɒ', 'gʁtdiaaɔ')
    end

    # Découpe l'IPA brute en segments suite-de-voyelles / consonne.
    def segments(phones)
      segs = []
      vowel = false
      phones.each_char do |ch|
        if ch.match?(/\p{Mn}/u)
          segs.last << ch unless segs.empty?
        elsif ch.match?(PHONEME_VOYELLE)
          if vowel && segs.any?
            segs.last << ch
          else
            segs << ch.dup
          end
          vowel = true
        else
          segs << ch.dup
          vowel = false
        end
      end
      segs
    end

    # -- alignement lettres/phones --------------------------------------

    def expected_consonant(ch, nxt)
      case ch
      when 'c' then VOYELLES_ADOUCISSANTES.include?(nxt) ? 's' : 'k'
      when 'g' then VOYELLES_ADOUCISSANTES.include?(nxt) ? 'ʒ' : 'g'
      when 'ç' then 's'
      when 'h' then nil
      else LETTRES_CONSONNES[ch]
      end
    end

    # Aligne un mot orthographique sur segs à partir de cursor.
    # next_vowel_initial : si le mot suivant commence par une voyelle (ou un
    # h muet), ce qui indique qu'espeak-ng a élidé un schwa final.
    # Renvoie [pairs, new_cursor, tags] avec des paires [phone, restauré ?]
    # et, pour chacune, les lettres [début, fin exclue] du mot qui l'écrivent ;
    # ou nil quand le mot ne peut pas être aligné sûrement.
    def align_word(word, segs, cursor, next_vowel_initial: false, next_word: nil,
                   prev_fragment: false, dierese: false, dierese_words: nil,
                   cluster_words: nil, ent_words: nil, count_mute_e: false, e_words: nil)
      a = Aligner.new(word: word, segs: segs, out: [], tags: [], i: 0, cursor: cursor,
                      n: word.size, prev_cons: nil, prev_vowel_phone: false,
                      run_split: false, next_vowel_initial: next_vowel_initial,
                      next_word: next_word, prev_fragment: prev_fragment,
                      dierese: dierese, dierese_words: dierese_words,
                      cluster_words: cluster_words, ent_words: ent_words,
                      count_mute_e: count_mute_e, e_words: e_words)
      a.run ? [a.out, a.cursor, a.tags] : nil
    end

    # -- scansion ------------------------------------------------------

    # Initial voyelle phonétique : commence par une lettre voyelle, ou par h
    # suivi d'une voyelle (le h est toujours muet en français, muet ou aspiré,
    # donc le mot commence quand même par un SON voyelle : hasard -> /azaʁ/).
    # Sert au découpage des suites / aux frontières (au hasard -> o-a-zaʁ).
    # « y » suivi d'une voyelle = glide /j/ (Yosen, yeux) : initiale
    # CONSONANTIQUE pour l'élision (peintre Yosen -> pein-tʁə, pas d'élision),
    # mais la liaison d'une consonne finale du mot précédent a bien lieu
    # (les yeux ->lez-jø, des yachts -> de-zjat).
    def y_glide?(word)
      w = word.to_s.downcase
      w[0] == 'y' && w[1].to_s.match?(LETTRE_VOYELLE)
    end

    # Initiale prenant la liaison (voyelle, h muet, ou y-glide).
    def liaison_initial?(word)
      vowel_initial?(word) || y_glide?(word)
    end

    def vowel_initial?(word)
      first = word[0].to_s
      # « y » suivi d'une voyelle est le glide /j/ (CONSONNE) : Yosen, yacht,
      # yeux commencent par un son consonantique — pas d'élision devant eux
      return false if first == 'y' && word[1].to_s.match?(LETTRE_VOYELLE)
      return true if first.match?(LETTRE_VOYELLE)

      first == 'h' && word[1].to_s.match?(LETTRE_VOYELLE)
    end

    # h aspiré (petite liste, familles par préfixe) : bloque élision/liaison.
    def h_aspiré?(word)
      return false unless word[0].to_s == 'h' && word[1].to_s.match?(LETTRE_VOYELLE)

      H_ASPIRÉ.any? { |h| word == h || word.start_with?(h) }
    end

    # L'élision/la liaison a lieu devant une voyelle ou un h MUET — jamais
    # devant un h aspiré (« le hasard » n'élide pas, « l'homme » élide).
    def elides_before?(word) = vowel_initial?(word) && !h_aspiré?(word)

    def words_of(line)
      line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ').gsub(/['’-]/, ' ')
          .scan(/[a-zà-ÿœ]+/u)
    end

    # Pour chaque mot de la ligne, indique s'il est directement suivi d'une
    # pause graphique (, ; : ! ? … —). Le e muet d'un tel mot n'est pas
    # compté (rêche, -> ʁɛʃ), comme en fin de vers.
    # Pour chaque mot de la ligne, indique s'il est attaché au précédent par
    # un trait d'union (dis-je, est-ce, prends-le).
    def hyphen_flags(line, words)
      toks = line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ').scan(/([^a-zà-ÿœ]*)([a-zà-ÿœ]+)/u)
      toks.map { |lead, _w| lead.end_with?('-') }.first(words.size)
    end

    def pause_flags(line, words)
      toks = line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ')
                 .scan(/([a-zà-ÿœ]+)([^a-zà-ÿœ]*)/u)
      flags = toks.map { |_w, tail| tail.match?(/[.,;:!?…—]/) }
      flags.fill(false, words.size...flags.size) if flags.size < words.size
      flags.first(words.size)
    end

    # Mètres de vers attendus, pairs (utilisés par le mode classique pour le
    # re-scan d'un vers hors mètre — Scansion::Classique.auto_line)

    # Mètre dominant du contexte (vers voisins) — voir Scansion::Classique
    # (context_meter, auto_line, pull_to_meter). Sert en mode contemporain
    # au tirage vers le mètre (règle 3.1).
    def context_meter(counts, idx, window: 5, threshold: 0.7)
      Classique.context_meter(counts, idx, window: window, threshold: threshold)
    end

    # Détection du régime d'un texte (mode :auto) : :classique ou
    # :contemporain — voir Scansion::Classique.detect_mode. La 1re passe
    # compte l'e muet (comptage classique) pour mesurer les longueurs et
    # extraire les rimes de fin de vers (clés de rime strictes).
    # @param lines [Array<String>] les vers du poème
    # @param cache [Hash, nil] cache partagé optionnel
    # @return [Symbol] :classique ou :contemporain
    def detect_mode(lines, cache: nil)
      detect_mode_from(first_pass(lines, cache || {}))
    end

    # 1re passe (e muet compté, sans diérèse) : un Result aligné par ligne,
    # nil pour les lignes vides ou non alignées. Partagée par detect_mode et
    # process_lines pour que les deux détectent le régime de la même façon.
    def first_pass(lines, cache)
      lines.map do |l|
        next nil if l.strip.empty?

        r = scan_line(l, dierese: false, cache: cache, count_mute_e: true, pause_e: true)
        r.aligned ? r : nil
      end
    end

    # Régime d'après une 1re passe (longueurs ET rimes de fin de vers).
    def detect_mode_from(results)
      counts = results.map { |r| r&.syllables }
      keys = results.map { |r| r && Classique.rhyme_key(r) }
      Classique.detect_mode(counts, keys: keys)
    end

    # Lève ArgumentError si +mode+ n'est pas un régime résolu.
    def validate_mode!(mode)
      return if %i[classique contemporain].include?(mode)

      raise ArgumentError,
            "mode inconnu : #{mode.inspect} (attendu : :auto, :classique, :contemporain)"
    end

    # Mots candidats à un « +1 » en mode classique — voir Scansion::Classique.
    def fix_candidate_words(line) = Classique.fix_candidate_words(line)

    # Point d'entrée public. Le régime se choisit par `mode` :
    #
    # - :auto (défaut) — détection du régime sur la 1re passe (voir
    #   Scansion.detect_mode) : pour une ligne seule, :classique si son
    #   compte (e muet compté) tombe sur un mètre pair [6, 8, 10, 12],
    #   :contemporain sinon.
    # - :classique — 1re passe avec l'e muet compté devant une consonne,
    #   puis re-scan vers un mètre pair [6, 8, 10, 12] si le vers est hors
    #   mètre (diérèse globale + e des -re comptés, e devant pause,
    #   puis ciblage mot à mot) — Scansion::Classique.auto_line. Priorité
    #   aux longueurs de vers classiques paires, à la césure et aux accents
    #   de groupe. Aucun tirage 3.2.
    # - :contemporain — e caduc non compté devant une consonne, pas de
    #   diérèse. Le tirage vers le mètre du poème (règle 3.1, dans
    #   process_lines) et le tirage accentuel 3.2 (Scansion::Rythme, dans
    #   Accents.analyze_line(s)) s'appliquent dans ce régime.
    #
    # @param line [String] un vers (ou une ligne de texte)
    # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
    # @param cache [Hash, nil] cache partagé optionnel (voir process_lines) :
    #   chaque paire (ligne, options) n'est scannée — et espeak-ng relancé —
    #   qu'une fois
    # @return [Scansion::Result] résultat de la scansion
    def process_line(line, mode: :auto, cache: nil)
      if mode == :auto
        r0 = scan_line(line, dierese: false, cache: cache, count_mute_e: true, pause_e: true)
        mode = Classique.detect_mode([r0.aligned ? r0.syllables : nil])
      end
      validate_mode!(mode)

      classique = (mode == :classique)
      # la 1re passe garde le comptage classique de l'e muet devant consonne
      # en mode classique (sinon elle pourrait tomber sur 10 et arrêter là) ;
      # en mode contemporain, l'e muet n'est pas compté.
      r = scan_line(line, dierese: false, cache: cache,
                          count_mute_e: classique, pause_e: classique)
      # mode classique : re-scan vers un mètre pair si hors mètre
      # (diérèses, e des -re, ciblage mot à mot) ; la pause ne fait pas
      # taire le e (pause_e, règle 1.5 a)
      r = Classique.auto_line(line, r, cache: cache) if classique
      # mode contemporain : e caduc et diérèse u de la règle 1.2 b
      r = ECaduc.apply(line, r, cache: cache) unless classique
      r
    end

    # Point d'entrée par lot. Le régime se choisit par `mode` pour TOUT le
    # texte — :auto (défaut) détecte le régime sur une 1re passe (voir
    # Scansion.detect_mode : majorité de mètres pairs -> :classique), ou
    # :classique / :contemporain explicitement (cas limites).
    #
    # En mode contemporain, la règle 3.1 s'applique (Scansion::Classique
    # .pull_to_meter) : un vers hors mètre [6,8,10,12] est re-scanné avec l'e
    # caduc compté quand les vers voisins ont un mètre dominant M
    # (context_meter), retenu si le résultat fait exactement M —
    # « les gouttes du dernier envol » -> 8 dans un poème d'octosyllabes.
    #
    # @param lines [Array<String>] les vers du poème
    # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
    # @param cache [Hash, nil] cache partagé optionnel (aussi réutilisé par la
    #   couche accents pour le tirage contemporain, règle 3.2)
    # @return [Array<Scansion::Result>] un résultat par ligne (dans l'ordre)
    def process_lines(lines, mode: :auto, cache: nil)
      cache ||= {}
      first = first_pass(lines, cache)
      counts = first.map { |r| r&.syllables }
      # même détection que Scansion.detect_mode (longueurs + rimes), pour que
      # la couche accents, qui la rappelle, voie le même régime
      mode = detect_mode_from(first) if mode == :auto
      validate_mode!(mode)
      lines.each_with_index.map do |l, i|
        r = process_line(l, mode: mode, cache: cache)
        # règle 3.1 (Scansion::Classique) : mode contemporain seulement —
        # vers régulier hors mètre tiré vers le mètre dominant M voisin
        if mode == :contemporain && r.aligned && !METRES.include?(r.syllables)
          r = Classique.pull_to_meter(l, counts, i, cache: cache) || r
        end
        r
      end
    end

    # Enveloppe mémoïsante autour de compute_scan_line : avec un cache partagé
    # (voir process_lines), chaque paire (ligne, dierese)
    # n'est calculée — et espeak-ng relancé — qu'une fois.
    #
    # Ciblage mot à mot, indépendant du régime :
    # - dierese_words: [mots] (avec dierese: false) — diérèse sur ces seuls
    #   mots, sans compter les e muets du vers ;
    # - e_words: [mots] — e final de ces seuls mots compté devant consonne,
    #   jusque dans l'aligneur (-es pluriel non déterminant, -Cre compris).
    # mute_e_words (tirage 3.2, Scansion::Rythme) n'agit qu'à l'élagage : le
    # -es pluriel non déterminant n'y retrouve pas son e.
    # - elide_words: [mots] — e final de ces mots en -es élidé devant une
    #   voyelle (licence classique : Jean-Jacques au, certes ! il ; re-scan
    #   classique 3.4 c).
    def scan_line(line, dierese: false, cache: nil, dierese_words: nil, cluster_words: nil,
                  ent_words: nil, pause_e: false, count_mute_e: false,
                  mute_e_words: nil, e_words: nil, elide_words: nil)
      opts = { dierese: dierese, dierese_words: dierese_words, cluster_words: cluster_words,
               ent_words: ent_words, pause_e: pause_e, count_mute_e: count_mute_e,
               mute_e_words: mute_e_words, e_words: e_words&.map(&:downcase), elide_words: elide_words }
      return compute_scan_line(line, **opts) unless cache

      key = [line, *opts.values]
      cache.key?(key) ? cache[key] : (cache[key] = compute_scan_line(line, **opts))
    end

    # +opts+ : les options de scan_line (toutes présentes)
    def compute_scan_line(line, **opts)
      # normalise une fois pour que words_of et espeak voient les mêmes lettres
      clean = normalize_input(line)
      words = words_of(clean)
      if words.empty?
        return Result.new(text: line, raw: '', phones: '',
                          syllables: 0, aligned: true, dierese: 0, graphies: [])
      end

      raw = espeak(clean)
      segs = segments(raw)
      words_out = align_line(words, segs, opts)
      unless words_out
        # repli sûr : sortie brute d'espeak, sans restauration
        return Result.new(text: line, raw: raw, phones: mark_syllables(segs),
                          syllables: count_syllables(segs), aligned: false, dierese: 0)
      end

      paused = pause_flags(clean, words)
      glide_pronoun_y(words_out, words, paused, opts)
      prune_restored_schwas(words_out, paused, opts, hyphen_flags(clean, words))
      flat, barriers, noyaux = flatten_words(words_out, words, paused)
      phones = mark_syllables(flat, barriers, noyaux)
      Result.new(text: line, raw: raw, phones: phones,
                 syllables: count_syllables(flat, barriers, noyaux), aligned: true,
                 dierese: count_dieresis(words_out),
                 word_spans: word_spans_for(words, flat, barriers, noyaux),
                 graphies: Graphies.of_line(line, phones, words, words_out))
    end

    # Aligne chaque mot sur les segments d'espeak, dans l'ordre. Renvoie
    # [{ word:, pairs: [[phone, restauré?], ...] }, ...], ou nil si un mot ne
    # s'aligne pas ou si des segments restent non consommés.
    def align_line(words, segs, opts)
      words_out = []
      cursor = 0
      words.each_with_index do |w, k|
        res = align_word(w, segs, cursor,
                         next_vowel_initial: liaison_initial?(words[k + 1].to_s),
                         next_word: words[k + 1],
                         prev_fragment: k.positive? &&
                           %w[c j l d n s t m qu].include?(words[k - 1]),
                         dierese: opts[:dierese], dierese_words: opts[:dierese_words],
                         cluster_words: opts[:cluster_words], ent_words: opts[:ent_words],
                         count_mute_e: opts[:count_mute_e], e_words: opts[:e_words])
        return nil if res.nil?

        words_out << { word: w, pairs: res[0], tags: res[2] }
        cursor = res[1]
      end
      cursor == segs.size ? words_out : nil
    end

    # elide_words (licence classique) : un -es dont le s fait liaison
    # (Athènes et -> a-tɛ-nə-z…) perd son ə, la liaison reste.
    def elide_before_liaison(wout, next_word, opts)
      pairs = wout[:pairs]
      return unless opts[:elide_words]&.include?(wout[:word]) && pairs.size >= 2 &&
                    pairs[-2][0] == SCHWA && pairs.last[0] != SCHWA && elides_before?(next_word)

      [pairs, wout[:tags]].each { |a| a.delete_at(-2) }
    end

    # Règle 1.10 : un -te devant le t euphonique garde son e, pour ne pas
    # géminer le t (existe-t-il -> ɛg-zis-tə-til, chante-t-elle) ; ailleurs
    # le e reste muet (aime-t-il -> ɛm-til).
    def t_euphonic_geminate?(word, next_word) = next_word == 't' && word.to_s.match?(/te\z/)

    # Règle 1.11 b, mode contemporain : le pronom « y » devant un mot à
    # initiale vocalique, sans pause, est le glide /j/ (il y a -> il-ja, j'y
    # allais -> ʒja-lɛ). En classique (passes à pause_e) et en diérèse, il
    # reste voyelle (il y a -> il-i-a, 3 syllabes).
    def glide_pronoun_y(words_out, words, paused, opts)
      return if opts[:pause_e] || opts[:dierese]

      words_out.each_with_index do |w, k|
        next unless w[:word].casecmp?('y') && w[:pairs] == [['i', false]] && !paused[k] &&
                    vowel_initial?(words[k + 1].to_s)

        w[:pairs] = [['j', false]]
      end
    end

    # Élagage de scansion des schwas finaux restaurés par l'aligneur
    # (voir drop_final_schwa?). Modifie words_out en place.
    def prune_restored_schwas(words_out, paused, opts, hyphened = [])
      words_out.each_with_index do |w, k|
        pairs = w[:pairs]
        next_word = (words_out[k + 1] || {})[:word]
        elide_before_liaison(w, next_word, opts)
        next unless pairs.last && pairs.last[0] == SCHWA

        [pairs, w[:tags]].each(&:pop) if drop_final_schwa?(w[:word], next_word, paused[k], opts,
                                                           enclitic: hyphened[k] && w[:word] != 'le')
      end
    end

    # Le schwa final restauré de +word+ tombe-t-il ?
    def drop_final_schwa?(word, next_word, paused, opts, enclitic: false)
      dierese = opts[:dierese]
      pause_e = opts[:pause_e]
      count_mute_e = opts[:count_mute_e]
      pronounced = final_e_pronounced?(word, next_word, paused, opts)

      return true if next_word.nil? # fin de vers : e muet non compté
      # élision devant une voyelle / un h muet (sauf pluriel -es/-eux : e
      # prononcé) — mode contemporain : le -es pluriel non déterminant ne
      # garde pas son e de liaison (« jambes ouvertes » -> ʒɑ̃b-zu-vɛʁt)
      # Mode contemporain : un monosyllabe à e stable écrit en entier devant
      # une voyelle ne s'élide pas, c'est un hiatus (« c'est ce à quoi » ->
      # sɛ-sə-a-kwa, « prends-le avec » -> pʁɑ̃-lə-a ; règle 1.3) — sauf
      # le pronom postposé par un trait d'union, qui s'élide (« dis-je à »
      # -> di-ʒa, « est-ce encore » -> ɛ-sɑ̃).
      return false if elides_before?(next_word) && stable_schwa?(word) && !pause_e && !enclitic
      if elides_before?(next_word) &&
         (!plural_mute_e?(word) || opts[:elide_words]&.include?(word) ||
          (!dierese && !pause_e && !count_mute_e && !PLURAL_ES_DETS.include?(word)))
        return true
      end
      # devant une pause (, ; : ! ? …) ; pause_e (mode classique) : e compté, la pause ne change rien (règle 1.5 a).
      # Un monosyllabe à e stable (que, le, de) garde le sien : « Si bien
      # que, par moments » -> si-bjɛ̃-kə-paʁ.
      return true if paused && !pronounced && !pause_e && !stable_schwa?(word)
      # devant un h aspiré, ni élision ni enchaînement : le e final se dit,
      # quel que soit le régime (une haute idée -> y-nə-ot, une hache -> y-nə-aʃ,
      # le haïssiez -> lə-a-i-sje) — sauf après une voyelle, où il se tait
      # comme devant une consonne (vie hors -> vi-ɔʁ)
      return vowel_letter?(word.sub(/s\z/, '')[-2]) if h_aspiré?(next_word)

      # mode contemporain (mode: :contemporain) : l'e CADUC n'est jamais compté
      # devant une consonne (« mes pères criaient » -> pɛʁ, 8 syllabes) ;
      # en mode classique (mode: :classique, pause_e) il reste compté.
      # Exception : le schwa des monosyllabes grammaticaux (le, de, me,
      # te, se, que, ne, je, ce) est un « e fixe » — jamais élidé devant
      # une consonne (« le passé » -> lə-pa-se, 8 syllabes et non 7)
      !dierese && !pause_e && !count_mute_e && !pronounced && !stable_schwa?(word)
    end

    # Le e final de +word+ est-il PRONONCÉ (EXCEPTIONS_E_PRONONCE, -Cre en
    # contexte classique, ciblage mot à mot, exceptions de re_e_kept_before?) ?
    # Il reste alors compté même devant une pause : « ivre, complice » -> i-vʁə (2).
    # Deux drapeaux VOLONTAIREMENT différents : `on` (= Aligner#cluster_on?)
    # inclut count_mute_e, `on_pause` non. Un -Cre devant une pause n'est
    # protégé qu'avec la diérèse (re-scan classique) : avec le seul
    # count_mute_e (tirage contemporain), « ivre, » perd son e
    # (spec « ivre, » -> ivʁ).
    def final_e_pronounced?(word, next_word, paused, opts)
      cluster_words = opts[:cluster_words]
      on = cluster_words ? cluster_words.include?(word) : (opts[:dierese] || opts[:count_mute_e])
      on_pause = cluster_words ? cluster_words.include?(word) : opts[:dierese]
      opts[:mute_e_words]&.include?(word) || opts[:e_words]&.include?(word) ||
        t_euphonic_geminate?(word, next_word) || cr_e_pronounced?(word) || cluster_re_pronounced?(word, on_pause) ||
        re_e_kept_before?(word, next_word, on, paused: paused)
    end

    # Phones à plat du vers + barrières de mots [début dans flat, mot
    # précédent, pause après le mot précédent] (voir mark_syllables).
    # Renvoie aussi les NOYAUX FORCÉS : indices des /y/ restaurés par une
    # diérèse (nuée -> ny-e), noyaux même devant une voyelle (voir
    # syllable_nucleus?).
    def flatten_words(words_out, words, paused)
      flat = []
      barriers = []
      noyaux = []
      words_out.each_with_index do |w, k|
        barriers << [flat.size, words[k - 1], paused[k - 1]]
        w[:pairs].each do |ph, restored|
          noyaux << flat.size if restored && ph == 'y'
          flat << ph
        end
      end
      [flat, barriers, noyaux]
    end

    # nombre de diérèses appliquées (voyelles i/u restaurées par l'aligneur)
    def count_dieresis(words_out)
      words_out.sum do |w|
        w[:pairs].count { |ph, restored| restored && %w[i u y].include?(ph) }
      end
    end

    # spans mot -> indices de syllabes (pour les outils en aval, ex.
    # scansion/accents) : même règle de noyau que count_syllables
    # (syllable_nucleus?), donc les spans ne peuvent pas dériver du compte
    def word_spans_for(words, flat, barriers, noyaux = [])
      word_starts = barriers.map { |b| b[0] }
      syl = 0
      words.each_with_index.map do |w, k|
        start = barriers[k][0]
        fin = k + 1 < barriers.size ? barriers[k + 1][0] : flat.size
        first = syl
        syl += (start...fin).count { |fk| syllable_nucleus?(flat, fk, word_starts, noyaux) }
        { word: w, first: first, last: syl - 1 }
      end
    end
  end
end
