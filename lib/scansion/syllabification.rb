# frozen_string_literal: true

#
# syllabification.rb — cœur du gem scansion : phonétisation (espeak-ng par
# phonemizer_ffi d'abord, d'autres voies en repli : entree_espeak.rb) + alignement
# lettres/phonèmes + restauration du e muet + frontières et compte des syllabes
# (voir docs/scansion_rules.txt). Le point d'entrée du gem est lib/scansion.rb
# (qui require aussi scansion/accents et scansion/cli) ; on peut aussi ne
# charger que le cœur :
#   require "scansion/syllabification"
# (aucun require de phonemizer_ffi au chargement de ce fichier seul : les
# backends sont chargés paresseusement dans Scansion.espeak ; scansion/accents,
# lui, le charge d'emblée).

require 'open3'
require_relative 'version'
require_relative 'classique'
require_relative 'nombres'
require_relative 'cache_lignes'
require_relative 'e_caduc'
require_relative 'graphies'
require_relative 'mots_outils'
require_relative 'entree_espeak'
require_relative 'regles_alignement'
require_relative 'syllabes'
require_relative 'liaison_de_vers'

# Module principal du gem scansion : scansion (syllabification) des vers
# français — phonétisation espeak-ng via phonemizer_ffi, alignement
# lettres/phonèmes, restauration du e muet, diérèses contextuelles et
# comptage des syllabes. Voir docs/scansion_rules.txt pour les règles.
# Points d'entrée : Scansion.traiter_ligne / traiter_lignes (paramètre mode:),
# Scansion.detecter_mode, Scansion.espeak.
module Scansion
  SCHWA = 'ə'
  # Mètres de vers reconnus (tirage contextuel, règles 3.1/3.2).
  METRES = [6, 8, 10, 12].freeze
  # Mots d'une ligne potentiellement soumis à diérèse (règle 1.12) : « i » suivi
  # d'une voyelle, ou « y » après consonne ou h (hyacinthe, hyène),
  # « u » suivi de é/è/eu, d'un a ou d'un e/ê après consonne (tuer, mutuel ;
  # pas gu/qu), « ou » suivi de a/e/é/è/i/ï, et la famille de « ruine »
  # (UI_DIERESE_CLASSIQUE).
  MOT_DIERESE = /i[aàâäeéèêoôöœu]|[bcdfghjklmnpqrstvwxzç]y[aàâäeéèêoôöœu]|u[éè]|ueu|ua|oui|ouï|oua|ou[eéè]|
                 (?<![aeiouyàâäéèêëîïôöùûüœgq])u[eê]|\A(?:b?ruin|bruir|suicid)/x
  # « ui » scindé en vers classique, re-scan ciblé seulement (règle 1.12,
  # lexicale) : ruine, ruiné, bruine, bruire, suicide — ru-i-ne. Pas bruit,
  # fruit, nuit, détruire.
  UI_DIERESE_CLASSIQUE = /\A(?:b?ruin|bruir|suicid)/

  PHONEME_VOYELLE = /[aeiouyɛɔəɑøœæɒʌɪ]/
  LETTRE_VOYELLE = /[aeiouyàâäéèêëîïôöùûüœ]/
  # lettres voyelles par lesquelles un mot SUIVANT peut commencer, pour le
  # test du « e oral » dans e_final_elidable? (remet à -> ʁəmɛta n'est pas
  # une élision)
  INITIALE_VOYELLE = /\A[àaâäiîïoôöuùûüywœ]/u
  PHONEME_GLIDE = /\A[jɥw]/
  # segment qui commence par une voyelle ou un glide (rond noir -> nwaʁ)
  VOYELLE_OU_GLIDE = /\A(?:#{PHONEME_VOYELLE.source}|[jɥw])/
  VOYELLES_ADOUCISSANTES = %w[e i y é è ê].freeze # lettres qui adoucissent c/g

  DIGRAPHES_CONSONNES = {
    'ch' => 'ʃ', 'ph' => 'f', 'th' => 't',
    'qu' => 'k', 'ss' => 's', 'ck' => 'k', 'gn' => 'ɲ', 'sh' => 'ʃ',
    'ng' => 'ŋ' # emprunts en -ing quand espeak-ng dit ŋ (parking -> pɑkiŋ)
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
    ent ents nt nts nte ntes ns nc ms cs gts ct cts pt pts s t ts d x z p ps g gt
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
  # (où, goût : le ù, le û ne prennent pas la voyelle du mot suivant, où il ->
  # u-il, goût amer -> gu-a-mɛʁ ; de même aî, eû : plaît, et -> plɛ-e,
  # eût un -> y-œ̃)
  DIGRAPHE_UN_PHONEME = { 'ai' => 1, 'aî' => 1, 'au' => 1, 'ou' => 1, 'où' => 1, 'oû' => 1, 'eu' => 1,
                          'eû' => 1, 'ei' => 1, 'ay' => 1, 'ey' => 1, 'ui' => 2,
                          'ue' => 1, 'oe' => 2 }.freeze # boeufs -> b-øo

  # « ui » en deux voyelles après consonne + l/r (règle 2.8 h, lexicale) :
  # fluide, fluidité, superfluide, druide, druidesse.
  UI_VOYELLE = /(?:fl|dr)ui(?:d)/

  # Lettres dont la consonne finale fait liaison devant un mot à initiale
  # vocalique (elle reste donc l'ATTAQUE de la syllabe suivante :
  # les amis -> le-za-mi ; est autre -> ɛ-totʁ).
  # Lettre finale -> sons de liaison possibles (dévoisement compris).
  LETTRES_LIAISON = { 's' => %w[z s], 'x' => %w[z s], 'z' => %w[z s], 'd' => %w[t d],
                      't' => %w[t], 'g' => %w[k g], 'b' => %w[p b], 'n' => %w[n],
                      'm' => %w[m n], 'f' => %w[v] }.freeze

  # consonne finale prononcée avec sa valeur de liaison devant une voyelle
  # (les amis -> le-za-mi, quand il -> kɑ̃-til, grand ami -> gʁɑ̃-ta-mi...)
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
  DETERMINANTS_PLURIEL_ES = %w[les des mes tes ses ces nos vos leurs].freeze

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
  # Voir h_aspiré? / elide_devant?.
  H_ASPIRÉ = %w[haie hai haï hach haddock hagard haillon hâl halet halèt halle hallier halte hamac hameau hampe
                hamster hanche handicap hangar hanneton hant happ harangu haras harass harcel harcèl harde hardi
                harem hareng hargn haricot haridelle harnach harnais harpe harpi harpon hasard hât hauban haubert
                hauss haut havane havre heaume henné hennin hennir hennis hère hériss hernie héron héros herse
                hêtraie hêtre heurt hibou hideu hideur hidalgo hiérarch hiss hobereau hoch holland homard hongr
                hont hoquet horde horion hors hotte houblon houe houille houle houppe hourra hourvari houseau
                houspill housse houx hublot huche hue hué huguenot huit hulotte hulul hun huppe hure hurl hussard
                hutte].freeze

  # Exceptions lexicales (docs/scansion_rules.txt 1.7 c) : le e final de ces
  # mots en -rre est prononcé devant une consonne, aussi en contemporain
  # (guerre -> gɛ-ʁə, tonnerre -> tɔ-nɛ-ʁə). Les mots en -Cre (astre, entre,
  # être, ombre…) n'y figurent plus : la règle générale 1.7 b leur donne
  # leur e devant toute consonne. Devant une pause, il reste compté dans les
  # deux régimes ; devant une voyelle ou en fin de vers, l'élagage normal
  # s'applique (élision / non compté).
  EXCEPTIONS_E_PRONONCE = %w[guerre tonnerre].freeze

  # Résultat de la scansion d'un vers (voir Scansion.traiter_ligne /
  # Scansion.traiter_lignes) :
  # - +texte+         : vers d'origine ;
  # - +brut+          : sortie IPA brute d'espeak-ng ;
  # - +phones+        : syllabes séparées par « - » (ex. "la-bɛl-ta-blə-ʁɔ̃d") ;
  # - +syllabes+      : nombre de syllabes comptées ;
  # - +aligne+        : true si l'alignement lettres/phonèmes a réussi (false =
  #                     repli sur la sortie brute d'espeak-ng, voir #repli?) ;
  # - +dierese+       : nombre de diérèses appliquées ;
  # - +etendues_mots+ : pour chaque mot, { mot:, debut:, fin: } = indices de ses
  #                     syllabes dans +phones+ (nil en repli non aligné) ;
  # - +graphies+      : pour chaque syllabe de +phones+, ses morceaux phonétiques
  #                     (Graphie) avec les lettres de +texte+ qui les écrivent
  #                     (nil en repli non aligné).
  Resultat = Struct.new(:texte, :brut, :phones, :syllabes, :aligne, :dierese,
                        :etendues_mots, :graphies, keyword_init: true) do
    # true si le vers est retombé sur la sortie brute d'espeak-ng (pas d'alignement)
    def repli? = !aligne
  end

  # État mutable de l'alignement d'UN mot orthographique sur les segments
  # phonétiques (voir aligner_mot). Un Struct pour que les méthodes avancer
  # partagent et modifient l'index de lettre / le curseur de segments sans
  # longue liste de paramètres. avancer renvoie true (lettre consommée, on
  # continue), :done (arrêt : alignement réussi tôt — terminaison muette alors
  # que les segments sont épuisés) ou false (alignement impossible → le vers
  # entier retombe sur espeak brut).
  # @private
  Aligneur = Struct.new(
    :mot, :segs, :sortie, :marques, :i, :curseur, :n,
    :cons_prec, :voyelle_prec, :coupe_serie,
    :suivant_vocalique, :mot_suivant, :fragment_prec, :dierese,
    :mots_dierese, :mots_re, :mots_ent, :compter_e_muet, :mots_e,
    :dierese_u_seule, :indices_e, :indice,
    keyword_init: true
  ) do
    include ReglesAlignement

    # Diérèse active pour le mot courant : en mode ciblé (mots_dierese
    # renseigné — nil = diérèse globale, [] = aucune), seuls les mots listés
    # sont coupés en deux syllabes.
    def dierese_active?
      mots_dierese ? mots_dierese.include?(mot) : dierese
    end

    # Diérèse du « i »/« y » + voyelle (lion -> li-jɔ̃) : coupée quand le
    # ciblage ne vise que les « u »/« ou » (dierese_u_seule, diérèse u du
    # vers contemporain) — situation garde sjɔ̃ (si-ty-a-sjɔ̃).
    def dierese_i_active?
      dierese_active? && !dierese_u_seule
    end

    # e final d'un mot en -re compté (mode classique) : même ciblage
    # que la diérèse via mots_re. compter_e_muet (1re passe du mode
    # classique) active aussi ce comptage sans activer les diérèses.
    def re_actif?
      (mots_re ? mots_re.include?(mot) : (dierese || compter_e_muet)) ||
        e_actif?
    end

    # e final compté pour ce mot (mots_e, ciblage explicite mot à mot :
    # voir Scansion.scander_ligne) — -es pluriel et -Cre compris.
    def e_actif?
      mots_e&.include?(mot.to_s.downcase) || indices_e&.include?(indice) || false
    end

    # -ent prononcé (3e personne du pluriel : t'arrivent, surgissent, marquent)
    # : ciblage mot à mot uniquement (mots_ent), jamais en passe globale.
    def ent_actif?
      mots_ent ? mots_ent.include?(mot) : false
    end

    # marques (parallèle à sortie) : pour chaque paire émise, les lettres
    # [début, fin exclue] du mot consommées par le step qui l'a émise.
    def derouler
      while i < n
        i0 = i
        k0 = sortie.size
        r = avancer
        return false if r == false

        (sortie.size - k0).times { marques << [i0, [i, n].min] } # un digramme final peut avancer i après n
        break if r == :done
      end
      true
    end

    # Consomme une lettre du mot. Aiguille vers avancer_voyelle / avancer_consonne.
    def avancer
      ch = mot[i]
      two = mot[i, 2]

      if curseur >= segs.size
        rest = mot[i..]
        if rest.match?(/\Aents?\z/)
          sortie << ['ɑ̃', true] if ent_actif? # -ent prononcé (3e pl.) : ɑ̃ restauré
          self.i = n # désinence -ent : sinon jamais restaurée
        elsif rest.match?(FINALES_MUETTES)
          return :done
        elsif i.positive? && rest[0] == mot[i - 1]
          self.i += 1 # lettre redoublée en toute fin (pierre -> pjɛʁ)
        elsif rest.match?(/\Aes?\z/)
          if i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) &&
             !Scansion.re_prononce?(mot, re_actif?)
            # e après une lettre voyelle : jamais restauré (gravée)
          else
            sortie << [SCHWA, true] # e muet final : on le restaure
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

      head = segs[curseur]
      head_vowel = head[0].match?(PHONEME_VOYELLE)

      # digrammes de consonnes
      if DIGRAPHES_CONSONNES[two] &&
         (head[0] == DIGRAPHES_CONSONNES[two] ||
          (DIGRAPHES_ALT[two] && head[0] == DIGRAPHES_ALT[two]))
        sortie << [head, false]
        self.curseur += 1
        # espeak-ng peut rendre ɲ par n+j (éteignent -> etɛnj...)
        if two == 'gn' && head[0] == 'n' && segs[curseur] &&
           segs[curseur][0] == 'j'
          sortie << [segs[curseur], false]
          self.curseur += 1
        end
        self.i += 2
        self.cons_prec = two
        return true
      end

      if ch.match?(LETTRE_VOYELLE)
        avancer_voyelle(ch, head, head_vowel)
      else
        avancer_consonne(ch, head, head_vowel)
      end
    end

    # -es pluriel non déterminant en mode contemporain : PAS de restauration du
    # schwa de liaison (règle 1.3, pluriels, voir Scansion.pluriel_es_contemporain?)
    def pluriel_es_ignore?
      Scansion.pluriel_es_contemporain?(mot, dierese, compter_e_muet, mots_e) && !indices_e&.include?(indice)
    end

    # Une lettre voyelle face à la tête de segment courante. Chaque règle
    # renvoie true si elle s'applique (lettre consommée), nil sinon ; elles
    # sont essayées dans l'ordre, la première qui s'applique gagne. false :
    # aucune règle ne s'applique, l'alignement du vers échoue.
    def avancer_voyelle(ch, head, head_vowel)
      voyelle_liaison_pluriel_es(ch, head_vowel) || voyelle_d_emprunt(ch, head) ||
        voyelle_finale_muette(head, head_vowel) ||
        voyelle_u_muet_apres_gq(ch) ||
        voyelle_e_final_elide(head) ||
        voyelle_terminaison_ent(ch, head) ||
        voyelle_e_adoucissant(ch) ||
        voyelle_hiatus_muet(ch, head) ||
        voyelle_dierese_u(ch, head) ||
        voyelle_dierese_ou(ch, head) ||
        voyelle_i_synerese(ch, head) ||
        voyelle_u_apres_groupe_liquide(ch, head) ||
        voyelle_i_apres_y_double_j(ch, head) ||
        (ch == 'e' && e_interne_apres_voyelle(head)) || voyelle_noyau(ch, head, head_vowel) ||
        voyelle_apres_glide_y(head) || voyelle_ou_sans_noyau(ch, head) ||
        voyelle_glide(ch, head) ||
        voyelle_e(ch, head) ||
        voyelle_seconde_lettre_digramme ||
        voyelle_initiale_muette ||
        false
    end

    # pluriel en -es devant un mot à initiale vocalique : le e muet est
    # PRONONCÉ avec liaison du s (« nouvelles amours » -> nu-vɛ-lə-za-muʁ)
    def voyelle_liaison_pluriel_es(ch, head_vowel)
      return unless ch == 'e' && mot[i..].to_s == 'es' && suivant_vocalique &&
                    !head_vowel && Scansion.pluriel_e_muet?(mot) &&
                    !pluriel_es_ignore?

      sortie << [SCHWA, true]
      self.i += 1
      self.voyelle_prec = true
      true
    end

    # une lettre voyelle qui amorce une terminaison muette de plusieurs
    # lettres devant un phone consonne n'est pas prononcée du tout
    # (boeufs -> bø, le « ufs » est muet ; les terminaisons d'une seule
    # lettre, comme le u de « tu », sont laissées à la branche glide)
    def voyelle_finale_muette(head, head_vowel)
      return unless !head_vowel && !head.match?(PHONEME_GLIDE) &&
                    mot[i..].to_s.length >= 2 &&
                    Scansion.finale_muette_depuis?(mot, i) &&
                    !mot[i..].to_s.end_with?('x') && # le x de -aux/-eux peut faire liaison (beaux yeux)
                    # ni la finale dont la consonne de liaison suit (jouait un -> ʒwɛ-tœ̃, avouait-il)
                    !(suivant_vocalique && LETTRES_LIAISON.fetch(mot[-1], []).include?(head[0])) &&
                    !Scansion.finale_ent?(mot, i) # -ent a sa propre règle

      # pluriel en -es devant une voyelle : le e muet est prononcé avec
      # liaison du s (« nouvelles amours » -> nu-vɛ-lə-za-muʁ), sauf en mode
      # contemporain pour les non-déterminants (règle 1.3, pluriels)
      if mot[i..].to_s == 'es' && suivant_vocalique &&
         Scansion.pluriel_e_muet?(mot) &&
         !pluriel_es_ignore?
        sortie << [SCHWA, true]
      end
      self.i = n
      true
    end

    # u muet après g/q suivi d'une voyelle (guerre, qui)
    def voyelle_u_muet_apres_gq(ch)
      return unless ch == 'u' && %w[g q].include?(cons_prec) &&
                    Scansion.lettre_voyelle?(mot[i + 1])

      self.i += 1
      self.cons_prec = nil
      true
    end

    # e muet final devant un mot suivant à initiale vocalique : espeak-ng
    # l'a élidé, donc on restaure un schwa SANS consommer la tête de segment
    # (conditions exactes dans e_final_elidable?) ; l'élagage de scansion
    # (calculer_scansion) retire à nouveau ce schwa restauré (élision).
    def voyelle_e_final_elide(head)
      return unless Scansion.e_final_elidable?(mot, i, head, sortie, suivant_vocalique, mot_suivant, dierese) &&
                    # mode contemporain : -es pluriel non déterminant sans e de liaison
                    !pluriel_es_ignore?

      sortie << [SCHWA, true]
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
    def voyelle_terminaison_ent(ch, head)
      return unless ch == 'e' && Scansion.finale_ent?(mot, i) &&
                    head[0] != SCHWA && !head.match?(/̃/)

      if ent_actif?
        # -ent prononcé (3e pers. pl.) : on abandonne le t de liaison
        # éventuel et on émet la nasale (celle d'espeak si présente, ɑ̃ sinon)
        self.curseur += 1 if head[0] == 't'
        if segs[curseur] && segs[curseur][0].match?(/̃/)
          sortie << [segs[curseur], true]
          self.curseur += 1
        else
          sortie << ['ɑ̃', true]
        end
        self.i = n
      elsif suivant_vocalique && head[0] == 't'
        sortie << [head, false] # liaison du t
        self.curseur += 1
        self.i = n
      elsif i.positive? && mot[i - 1].match?(LETTRE_VOYELLE)
        self.i += 1 # -uent/-ient : le e fait partie du groupe voyelle précédent
      else
        sortie << [SCHWA, true]
        self.i = n
      end
      true
    end

    # e après un g/c adouci est muet (vengeance -> vɑ̃ʒɑ̃s, le « ge » ne
    # vaut que ʒ ; pages -> paʒ) — quand il est suivi d'une voyelle, ou
    # d'un s/x final après une voyelle (mais c'est garde son e : c initial)
    def voyelle_e_adoucissant(ch)
      # (le e final compté d'un -ce/-ge classique ne concerne que le e FINAL :
      # le e interne de vengeance, Georges reste muet)
      # Mais un e qu'espeak-ng a prononcé (douceâtre -> « əa ») garde son ə.
      return unless ch == 'e' && i >= 1 && %w[c g].include?(mot[i - 1]) &&
                    !(Scansion.finale_e_muet?(mot, i) && Scansion.re_prononce?(mot, re_actif?)) &&
                    segs[curseur].to_s[0] != SCHWA &&
                    (Scansion.lettre_voyelle?(mot[i + 1]) ||
                     (i >= 2 && mot[i - 2].match?(LETTRE_VOYELLE) &&
                      Scansion.finale_e_muet?(mot, i)))

      self.i += 1
      self.voyelle_prec = true
      true
    end

    # « muet/muette/muets/muettes » : le « ue » vaut /y.ɛ/ (hiatus), même hors
    # diérèse — mu-ɛ-tə fait 3 syllabes (et non myɛ-tə, 2). On émet le « u »
    # comme noyau /y/ et on laisse le « ɛ » dans le segment courant.
    def voyelle_hiatus_muet(ch, head)
      return unless ch == 'u' && mot.start_with?('muet') && mot[i + 1] == 'e' &&
                    head[0].match?(/[yɥ]/) &&
                    head.each_char.count { |c| c.match?(PHONEME_VOYELLE) } >= 2

      sortie << ['y', true]
      segs[curseur] = head[1..] # garder le « ɛ », absorber le glide
      self.i += 1
      self.voyelle_prec = true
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
    # En mode ciblé (mots_dierese : re-scan classique, diérèse u du vers
    # contemporain), aussi « u » + a/e/ê interne : suaves -> sy-av,
    # perpétuelle -> pɛʁ-pe-ty-ɛl, puant -> py-ɑ̃.
    # le glide peut aussi être « w » (dénoué -> de-nwe : le « ou » vaut /u/
    # et le « é » qui suit forme hiatus dé-nu-é en vers classique)
    def voyelle_dierese_u(ch, head)
      return unless dierese_active? && ch == 'u' &&
                    (mot[i + 1].to_s.match?(/[éè]/) ||
                     mot[(i + 1)..].to_s.match?(/\Aa(?:[sx])?\z/) ||
                     mot[(i + 1)..].to_s.start_with?('eu') ||
                     (mots_dierese && Scansion.u_dierese_ciblee?(mot, i))) && # ciblé : suaves, ruine
                    head[0].match?(/[yɥw]/) &&
                    (head.each_char.count { |c| c.match?(PHONEME_VOYELLE) } >= 2 ||
                     (segs[curseur + 1] && segs[curseur + 1][0].match?(PHONEME_VOYELLE)))

      sortie << [head[0] == 'w' ? 'u' : 'y', true] # voyelle restaurée : diérèse
      absorber_glide(head)
      self.i += 1
      self.voyelle_prec = true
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
    def voyelle_dierese_ou(ch, head)
      return unless dierese_active? && ch == 'o' && mot[i + 1] == 'u' &&
                    (mot[i + 2].to_s.match?(/[aéè]/) ||
                     (i.positive? && mot[i + 2] == 'e' && !mot.downcase.start_with?('fouet')) ||
                     (mots_dierese && mot[i + 2] == 'i')) && # ou+i ciblé (épanoui)
                    head[0] == 'w' &&
                    (head.length > 1 ||
                     (segs[curseur + 1] && segs[curseur + 1][0].match?(PHONEME_VOYELLE)))

      sortie << ['u', true] # voyelle restaurée : diérèse (le « ou » vaut u)
      absorber_glide(head)
      self.i += 2 # consommer « o » et « u »
      self.voyelle_prec = true
      true
    end

    # Diérèse : le glide en tête de segment est absorbé sans être émis. Il
    # garde le noyau qui le suit dans le même segment (le e de « é », le « a »),
    # ou consomme le segment s'il est isolé (ɥ).
    def absorber_glide(head)
      if head.length > 1
        segs[curseur] = head[1..]
      else
        self.curseur += 1
      end
    end

    # Tête de segment voyelle : la lettre (ou le digramme qu'elle ouvre) en
    # est le noyau.
    # Un e quasi final devant un mot SUIVANT à initiale vocalique ne
    # consomme jamais de segment voyelle : si la tête est une voyelle
    # autre que le schwa, elle appartient au mot suivant — la règle
    # voyelle_e_final_elide restaure sans consommer (ou voyelle_e le fait,
    # quand la tête est une consonne).
    # Devant un mot à initiale consonantique, une tête voyelle est celle
    # de ce mot (bouquet de -> bu-kɛ) et doit être consommée.
    def voyelle_noyau(ch, head, head_vowel)
      return unless head_vowel &&
                    !Scansion.e_final_avant_voyelle?(mot, i, head, sortie, suivant_vocalique)

      run = suite_voyelles(ch, head)
      eat = if run[:digraph] && !run[:boundary_run] && !run[:swallow_run] &&
               (run[:run_vowels] <= run[:digraph] || run[:glide_run])
              consommer_serie_entiere(head)
            else
              consommer_partie_serie(head, run[:digraph], run[:run_vowels], run[:boundary_run])
            end
      absorber_nasale_fermante(eat, run[:boundary_run])
      self.cons_prec = nil
      self.voyelle_prec = true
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
    def suite_voyelles(ch, head)
      digraph = DIGRAPHE_UN_PHONEME[ch + mot[i + 1].to_s]
      run_vowels = head.each_char.count { |c| c.match?(PHONEME_VOYELLE) }
      # supprimé quand la lettre courante est déjà la 2e lettre d'un
      # digramme avec la précédente (alouettes : ou+e -> le e compte
      # encore ; mais yeux : y est le glide j, donc eu EST un digramme)
      # — SAUF si la suite contient 2 voyelles (aiguille -> ɛ-g-yi-j :
      # le « ui » EST ici un digramme à 2 voyelles, contrairement à alouettes)
      digraph = nil if i.positive? &&
                       DIGRAPHE_UN_PHONEME.key?(mot[i - 1].to_s + ch) &&
                       run_vowels <= 1
      # la lettre courante est la 2e d'un digramme ET la suite contient
      # 2 voyelles : le digramme est la paire PRÉCÉDENTE (aiguille ->
      # ɛ-g-yi-j, le « ui » = 2 lettres u+i rendues par la suite « yi »)
      if digraph.nil? && i.positive? && run_vowels > 1 &&
         DIGRAPHE_UN_PHONEME.key?(mot[i - 1].to_s + ch)
        digraph = DIGRAPHE_UN_PHONEME[mot[i - 1].to_s + ch]
      end
      # un digramme dont la suite est une paire glide+voyelle (muette -> yɛ,
      # tuer -> ye) est prononcé comme la suite ENTIÈRE, pas coupée en deux
      glide_run = run_vowels == 2 && head[0].match?(/[ɥyjw]/)
      # un digramme à 2 voyelles (oe -> øo : Noël) dont la suite contient
      # exactement 2 voyelles devant un mot suivant à initiale vocalique
      # est ambigu : la suite peut chevaucher la frontière de mot
      # (boeufs au -> ø+o). Dans ce cas, ne prendre qu'UNE voyelle et
      # laisser le reste au mot suivant.
      boundary_run = suivant_vocalique && digraph.to_i > 1 &&
                     run_vowels == digraph && !glide_run
      # une suite glide+voyelle de 2 noyaux devant un mot suivant à initiale
      # vocalique ne peut pas être avalée entière : la 2e voyelle appartient
      # au mot suivant (étendue où -> « yu » = y de étendue + u de où)
      # — seulement si le mot s'arrête là (rien ou une terminaison muette
      # après ses lettres voyelles) : cruel à, perpétuelle expansion gardent
      # toute la suite « yɛ », le l les sépare du mot suivant
      after = mot[i..].to_s[/\A#{LETTRE_VOYELLE.source}+/o].to_s.length + i
      swallow_run = suivant_vocalique && run_vowels > digraph.to_i &&
                    (after == n || Scansion.finale_muette_depuis?(mot, after))
      { digraph: digraph, run_vowels: run_vowels, glide_run: glide_run,
        boundary_run: boundary_run, swallow_run: swallow_run }
    end

    # Le digramme prend toute la suite voyelle. Renvoie le nombre de lettres
    # consommées (2).
    def consommer_serie_entiere(head)
      # lettre muette d'une terminaison APRÈS une suite de voyelles déjà
      # coupée (coupe_serie) devant un mot à initiale vocalique : la voyelle
      # restante appartient au MOT SUIVANT, la lettre ne la consomme pas
      # (« cerveau alors » -> sɛʁ-vo | a-lɔʁ, et non sɛʁ-vo-a | lɔʁ —
      # sinon une frontière de groupe tombe au milieu du mot « alors »)
      if suivant_vocalique && coupe_serie &&
         Scansion.finale_muette_depuis?(mot, i) && head[0].match?(PHONEME_VOYELLE)
        self.coupe_serie = false
        # rien : on avance la lettre sans consommer de segment
      else
        sortie << [head, false]
        self.curseur += 1
      end
      # la 2e lettre du digramme peut encore être prononcée comme un
      # glide dans son propre segment (ay -> ɛ+j : rayonner -> ʁɛ-jɔn)
      # — seulement en milieu de mot, donc un digramme final (fou, tout)
      # ne vole jamais le glide initial du mot suivant
      if i + 2 < n && mot[i + 1] == 'y' && mot[i + 2] != 'l' &&
         segs[curseur] && segs[curseur][0].match?(PHONEME_GLIDE)
        sortie << [segs[curseur], false]
        self.curseur += 1
      end
      2
    end

    # Consommer la part du digramme dans la suite (ou UNE voyelle quand
    # il n'y a pas de digramme) : une suite peut chevaucher une frontière
    # de mot (violent héros -> segment « ɑ̃e » = ɑ̃ + é de héros ;
    # nuit est -> segment « yiɛ » = yi de nuit + ɛ de est). Renvoie le
    # nombre de lettres consommées.
    def consommer_partie_serie(head, digraph, run_vowels, boundary_run)
      take = digraph ? [run_vowels, digraph].min : 1
      take = 1 if boundary_run
      units = head.scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/o)
      consumed = units.first(take).join
      rest = head[consumed.length..].to_s
      # espeak-ng fait parfois écho à la 2e lettre du digramme
      # (règle 2.7 f) : on avale cet écho quand le mot se termine juste après le
      # digramme, ou en milieu de mot avant une consonne (mais ou entendre garde
      # la voyelle du mot suivant : mot suivant à initiale vocalique).
      # « ay » + i n'est pas un écho (pays -> pɛ-i : voir ay_voyelle_i?)
      if digraph && !ay_voyelle_i?(rest) && rest.length == 1 && rest.match?(PHONEME_VOYELLE) &&
         (mot[(i + 2)..].to_s.match?(/\A(?:s|x)?\z/) ||
          (!Scansion.lettre_voyelle?(mot[i + 2]) && mot[i + 2])) &&
         !suivant_vocalique
        rest = ''
      end
      if rest.empty?
        sortie << [head, false]
        self.curseur += 1
      else
        sortie << [consumed, false]
        segs[curseur] = rest
        self.coupe_serie = true
        return 1 if ay_voyelle_i?(rest)
      end
      digraph ? 2 : 1
    end

    # Avance de +eat+ lettres, en absorbant un n/m fermé, éventuellement à
    # travers un digramme de voyelles (maintenant : a+i+n -> ɛ̃) — mais pas
    # le e muet de -ent.
    def absorber_nasale_fermante(eat, boundary_run)
      absorbed_nasal = false
      j = i + eat
      nxt = segs[curseur].to_s[0]
      if mot[j].to_s.match?(/[nm]/) &&
         !Scansion.lettre_voyelle?(mot[j + 1]) &&
         !(nxt == mot[j] && %w[n m].include?(nxt)) && # hymne : le phone m est encore en attente
         !(nxt == 'ŋ' && %w[g k].include?(mot[j + 1])) # parking, tank : ng, n + k attendent leur ŋ
        eat = j - i + 1
        absorbed_nasal = true
      end
      self.i += eat
      # quand une suite chevauchant une frontière a été coupée
      # (boeufs au -> ø+o), les lettres restantes après le digramme peuvent
      # former une terminaison muette (boeufs -> bø, le « ufs » est muet)
      self.i = n if boundary_run && Scansion.finale_muette_depuis?(mot, i)
      # liaison de ce n/m devant une voyelle (un art -> œ̃naʁt)
      # — seulement quand le nasal est la dernière lettre du mot, pas une
      # lettre interne (montmartre ne doit pas faire liaison avec son propre m)
      return unless absorbed_nasal && suivant_vocalique && j == n - 1 &&
                    segs[curseur] && segs[curseur][0].match?(/[nm]/)

      sortie << [segs[curseur], false]
      self.curseur += 1
    end

    # glide devant une voyelle (vieux, huit, oi...)
    def voyelle_glide(ch, head)
      return unless head.match?(PHONEME_GLIDE) &&
                    (%w[i u o y].include?(ch) ||
                     (ch == 'a' && i.positive? && mot[i - 1].match?(LETTRE_VOYELLE)) ||
                     # e de eu/ei rendu comme un glide (joyeuse -> ʒwa-jøz)
                     (ch == 'e' && DIGRAPHE_UN_PHONEME.key?("e#{mot[i + 1]}")))

      glide_dierese_i(ch)
      sortie << [head, false]
      self.curseur += 1
      self.i += 1
      sauter_lettres_glide(ch)
      noyau_glide
      self.cons_prec = nil
      self.voyelle_prec = false
      true
    end

    # DIÉRÈSE : un « i » devant une voyelle pleine qu'espeak-ng a rendu
    # comme un glide compte pour DEUX syllabes en vers (lion -> li-jɔ̃,
    # violent -> vi-jo-lɑ̃, dieu -> di-jø) — sauf « hier » [jɛʁ], scindé
    # seulement en re-scan ciblé (hi-er) ; de même un
    # « y » après consonne ou h (hyacinthe -> i-ja-sɛ̃t, hyène -> i-jɛn), mais
    # pas après voyelle (voyage, royaume) ni en tête de mot (yeux)
    def glide_dierese_i(ch)
      return unless dierese_i_active? && (ch == 'i' || Scansion.y_scindable?(mot, i, ch)) &&
                    (mot != 'hier' || mots_dierese&.include?('hier')) && mot[i + 1].to_s.match?(/[aàâäeéèêoôöœu]/) &&
                    segs[curseur + 1] && segs[curseur + 1][0].match?(PHONEME_VOYELLE)

      sortie << ['i', true] # voyelle restaurée : diérèse
    end

    # Lettres absorbées par le glide après son émission.
    def sauter_lettres_glide(ch)
      # -il/-ill fait partie du glide (œil, soleil, jaillisse...) ;
      # idem pour une voyelle avalée quand aucun phone voyelle ne suit
      # (feuilles)
      self.i += 1 while mot[i] == 'l' ||
                        (Scansion.lettre_voyelle?(mot[i]) && mot[i] != 'e' &&
                         !(segs[curseur] && segs[curseur][0].match?(PHONEME_VOYELLE)))
      # « ou » rendu par le glide w devant un e non final (mouette -> m-w-ɛ-t,
      # ouest, jouer) : le « u » appartient au glide et la voyelle qui suit
      # est celle du e — sinon le u la prend et le e restaure un schwa
      # (mwɛ-ət)
      return unless ch == 'o' && mot[i] == 'u' && mot[i + 1] == 'e' &&
                    !Scansion.finale_e_muet?(mot, i + 1) &&
                    segs[curseur] && segs[curseur][0].match?(PHONEME_VOYELLE)

      self.i += 1
    end

    # un segment voyelle juste après le glide, en milieu de mot, est le
    # noyau de la lettre courante (a -> j+a : effroyable, voyage)
    # — mais jamais une voyelle NASALE : elle appartient à un n/m suivant
    # (voyant -> vwa-jɑ̃-t, pas vwa-ja-nt)
    def noyau_glide
      return unless i < n && segs[curseur] && segs[curseur][0].match?(PHONEME_VOYELLE) &&
                    !segs[curseur].match?(/̃/) &&
                    mot[i] != 'l' && !mot[i].match?(LETTRE_VOYELLE)

      sortie << [segs[curseur], false]
      self.curseur += 1
    end

    # Un « e » face à une tête consonne : muet dans les cas ci-dessous,
    # sinon c'est ici que l'e muet est restauré (schwa).
    def voyelle_e(ch, head)
      return unless ch == 'e'

      e_final_apres_voyelle || e_apres_voyelle(head) || e_apres_groupe_cr || e_apres_glide_y(head) ||
        e_pluriel_es_ignore || e_avant_lettre_voyelle(head) || restaurer_schwa
    end

    # le e FINAL après une lettre voyelle appartient au groupe voyelle
    # et n'est jamais compté (gravée -> gʁav, suivie -> syi-vi) ; un e
    # interne avant une consonne est compté (alouettes -> a-lou-e-tte)
    def e_final_apres_voyelle
      return unless i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) &&
                    Scansion.finale_e_muet?(mot, i) &&
                    !Scansion.re_prononce?(mot, re_actif?) &&
                    !Scansion.re_e_garde_devant?(mot, mot_suivant, re_actif?)

      e_muet
    end

    # e muet après un cluster -Cr- est MUET même devant une consonne :
    # sombre -> sɔ̃bʁ, nombre -> nɔ̃bʁ, mettre -> mɛtʁ, fièvre -> fjɛvʁ
    # (mais tables -> tablə : le -l- est conservé).
    # SAUF les exceptions EXCEPTIONS_E_PRONONCE (voir cr_e_prononce?) et,
    # en contexte classique (dierese), les mots en -Cre dont le e final
    # est compté (voir re_prononce? : notre -> no-tʁə) :
    # on laisse alors passer à la restauration normale (restaurer_schwa).
    def e_apres_groupe_cr
      return unless i >= 2 && mot[i - 1] == 'r' &&
                    !mot[i - 2].match?(LETTRE_VOYELLE) &&
                    Scansion.finale_e_muet?(mot, i) &&
                    !Scansion.cr_e_prononce?(mot) &&
                    !Scansion.re_prononce?(mot, re_actif?) &&
                    !Scansion.re_e_garde_devant?(mot, mot_suivant, re_actif?)

      e_muet
    end

    # e après un y prononcé comme glide (appuyer -> a-p-yi-j-e) : le « j »
    # et la voyelle qui suivent appartiennent à ce « e » (le r final reste
    # muet) — sinon le « j » bloquerait l'alignement du mot suivant
    def e_apres_glide_y(head)
      return unless head[0] == 'j' && i.positive? && mot[i - 1] == 'y'

      sortie << [head, false]
      self.curseur += 1
      if segs[curseur] && segs[curseur][0].match?(PHONEME_VOYELLE)
        sortie << [segs[curseur], false]
        self.curseur += 1
      end
      e_muet
    end

    # -es pluriel non déterminant en mode contemporain : pas de restauration
    # (règle 1.3, pluriels : « jambes ouvertes » -> ʒɑ̃b-zuvɛʁt, sans schwa
    # de liaison) — sauf un e que re_e_garde_devant? garde (autres
    # professeurs -> o-tʁə-pʁo-fɛ-sœʁ)
    def e_pluriel_es_ignore
      return unless mot[i..].to_s == 'es' && pluriel_es_ignore? &&
                    !Scansion.re_e_garde_devant?(mot, mot_suivant, re_actif?)

      e_muet
    end

    # e muet : restauration du schwa
    def restaurer_schwa
      sortie << [SCHWA, true]
      e_muet
    end

    # avance d'une lettre après un e (restauré ou muet)
    def e_muet
      self.i += 1
      self.voyelle_prec = true
      true
    end

    # deuxième lettre d'un digramme de voyelles (ai, au, ou, ui, eu...) :
    # un phone pour deux lettres, absorbée en silence ; aussi la voyelle
    # d'un mot à h muet après élision (l'homme -> lɔm)
    def voyelle_seconde_lettre_digramme
      return unless i.positive? && (mot[i - 1].match?(LETTRE_VOYELLE) || mot[i - 1] == 'h')

      self.i += 1
      self.cons_prec = nil
      self.voyelle_prec = true
      true
    end

    # voyelle initiale muette (alors -> lɔʁ)
    def voyelle_initiale_muette
      return unless i.zero?

      self.i += 1
      self.cons_prec = nil
      self.voyelle_prec = false
      true
    end

    # Une lettre consonne face à la tête de segment courante. Même contrat
    # que avancer_voyelle : règles essayées dans l'ordre, true / nil, false si
    # aucune ne s'applique.
    def avancer_consonne(ch, head, head_vowel)
      self.voyelle_prec = false
      exp = phone_attendu(ch, head)
      consonne_sc_muet(ch) ||
        consonne_sch(ch, head) || consonne_n_velaire(ch, head) ||
        consonne_h_muet(ch, head, exp) ||
        consonne_finale_avant_attaque_suivante(head) ||
        consonne_muette_dans_groupe(ch, head) ||
        consonne_r_avant_consonne(ch, head) ||
        consonne_lettre_muette(ch, head) ||
        consonne_l_muet_avant_s(ch, head) ||
        consonne_l_muet_avant_sh(ch, head) ||
        consonne_x(ch, head) ||
        consonne_affriquee(ch, head, exp) ||
        consonne_ll_glide(ch, head) ||
        consonne_t_initial_en_liaison(ch, head, head_vowel) ||
        consonne_nasale_attaque_suivante(ch, head, exp) ||
        consonne_double_avant_meme_attaque(ch, head) ||
        consonne_correspond(ch, head, exp) ||
        consonne_liaison_finale(ch, head) ||
        consonne_liaison_st_x(ch, head) ||
        consonne_liaison_r(ch, head) ||
        consonne_suite_fragment(head) ||
        consonne_voyelle_nasale(ch, head) ||
        consonne_finale_muette ||
        consonne_double(ch) ||
        false
    end

    # Phone consonne attendu pour la lettre courante (nil : lettre muette).
    def phone_attendu(ch, head)
      exp = Scansion.consonne_attendue(ch, mot[i + 1].to_s)
      # s intervocalique sonorisé en z (gueuse, désormais... ; aussi devant
      # un h muet : déshonneur -> de-zɔ-nœʁ)
      exp = 'z' if ch == 's' && i.positive? &&
                   mot[i - 1].match?(LETTRE_VOYELLE) &&
                   (Scansion.lettre_voyelle?(mot[i + 1]) || mot[i + 1] == 'h')
      # s initial sonorisé en z devant une consonne voisée quand espeak-ng
      # l'a fait (sveltesse -> zvɛltɛs)
      exp = 'z' if ch == 's' && i.zero? && head[0] == 'z'
      # s sonorisé en z au contact d'une consonne voisée, quand espeak-ng
      # l'a fait (disgrâce, Lesbos, desdites, disjointes, subsiste, transi)
      exp = 'z' if ch == 's' && head[0] == 'z' &&
                   (mot[i + 1].to_s.match?(/[bdgjvmnlr]/) || (i.positive? && mot[i - 1].match?(/[bn]/)))
      # le mot c' devant une voyelle -> s (c'est, c'était...)
      exp = 's' if ch == 'c' && mot == 'c' && suivant_vocalique
      # -tion/-tieux -> sjon (dilatation, captieux), mais question -> kɛstjɔ̃
      # et -tié/-tier gardent leur t (pitié -> pitje, sentier -> sɑ̃tje) :
      # ne se déclenche que si espeak-ng a réellement supprimé le t pour un s
      exp = 's' if ch == 't' && mot[i + 1] == 'i' &&
                   Scansion.lettre_voyelle?(mot[i + 2]) &&
                   mot[i - 1] != 's' && head[0] == 's'
      # second(e) se prononce avec un g dur (seconde -> səgɔ̃d)
      exp = 'g' if ch == 'c' && mot.start_with?('second')
      exp
    end

    # c muet dans sc- devant une voyelle douce (scellé -> sɛle, scintille)
    def consonne_sc_muet(ch)
      return unless ch == 'c' && i.positive? && mot[i - 1] == 's' &&
                    VOYELLES_ADOUCISSANTES.include?(mot[i + 1].to_s)

      self.i += 1
      true
    end

    # lettre sans phone attendu : h muet (x traité plus bas)
    def consonne_h_muet(ch, head, exp)
      return unless exp.nil? && ch != 'x'

      if ch == 'h' && head[0] == 'h'
        # h qu'espeak-ng a réellement prononcé (hier -> hiəʁ)
        sortie << [head, false]
        self.curseur += 1
      end
      self.i += 1
      self.cons_prec = 'h'
      true
    end

    # consonne muette dans un groupe :
    #  - g après n devant une consonne (longtemps -> lɔ̃tɑ̃)
    #  - p après m (compte -> kɔ̃t)
    #  - p devant t (sept -> sɛt)
    #  - t devant m (montmartre -> mɔ̃-maʁ-tʁ)
    #  - r devant l quand espeak l'a supprimé (waterloo -> wɔ-tə-lu)
    def consonne_muette_dans_groupe(ch, head)
      silent = (ch == 'g' && i.positive? && mot[i - 1] == 'n' && !%w[ɲ n g ʒ].include?(head[0])) ||

               (ch == 'p' && i.positive? && mot[i - 1] == 'm' && head[0] != 'p') ||
               (ch == 'p' && mot[i + 1] == 't' && head[0] == 't') ||
               (ch == 't' && mot[i + 1] == 'm' && head[0] != 't') ||
               (ch == 'r' && mot[i + 1] == 'l' && head[0] == 'l')
      return unless silent

      self.i += 1
      true
    end

    # r après une voyelle et devant une consonne qu'espeak-ng n'a pas dit,
    # comme dans un emprunt anglais (parking -> pɑkiŋ) : rendu, le r se dit en
    # français (pɑʁ-kiŋ). Pas devant l (waterloo, consonne_muette_dans_groupe),
    # ni dans une finale muette (« premiers échecs » -> pʁə-mje-ze-ʃɛk).
    def consonne_r_avant_consonne(ch, head)
      suivante = mot[i + 1].to_s
      return unless ch == 'r' && i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) &&
                    !suivante.empty? && !Scansion.lettre_voyelle?(suivante) &&
                    head[0] != 'ʁ' && !head[0].match?(PHONEME_VOYELLE) &&
                    !Scansion.finale_muette_depuis?(mot, i) # premiers échecs : -rs, liaison

      sortie << ['ʁ', true]
      self.i += 1
      true
    end

    # l muet devant un s final que espeak A bien sonorisé
    # (fils -> fis, mais ils -> il)
    def consonne_l_muet_avant_s(ch, head)
      return unless ch == 'l' && mot[i + 1] == 's' && i + 2 == n && head[0] == 's'

      sortie << [head, false]
      self.curseur += 1
      self.i = n
      self.cons_prec = 's'
      true
    end

    # l muet, s lu z, dans un composé de « gentils » devant h muet
    # (gentilshommes -> ʒɑ̃-ti-zɔm, comme bonshommes -> bɔ̃-zɔm)
    def consonne_l_muet_avant_sh(ch, head)
      return unless ch == 'l' && mot[i + 1] == 's' && mot[i + 2] == 'h' && head[0] == 'z' &&
                    L_FINAL_MUET.include?(mot[0..(i + 1)])

      sortie << [head, false]
      self.curseur += 1
      self.i += 2
      self.cons_prec = 's'
      true
    end

    # x -> ks (k + s éventuel) ; six, dix, existe -> gz...
    def consonne_x(ch, head)
      return unless ch == 'x' && (head[0] == 'k' || %w[s z g].include?(head[0]))

      sortie << [head, false]
      self.curseur += 1
      second = { 'k' => 's', 'g' => 'z' }[head[0]]
      if second && segs[curseur] && segs[curseur][0] == second
        sortie << [segs[curseur], false]
        self.curseur += 1
      end
      self.i += 1
      true
    end

    # j (ou g doux) d'un emprunt rendu par l'affriquée dʒ (job -> dʒɔb, jazz,
    # manager) : la lettre prend les deux phones
    def consonne_affriquee(ch, head, exp)
      return unless exp == 'ʒ' && head == 'd' && segs[curseur + 1].to_s[0] == 'ʒ'

      sortie << [head, false] << [segs[curseur + 1], false]
      self.curseur += 2
      self.i += 1
      self.cons_prec = ch
      true
    end

    # -ll- après une voyelle se rend par j (fille -> fij)
    def consonne_ll_glide(ch, head)
      return unless ch == 'l' && i.positive? && mot[i - 1].match?(LETTRE_VOYELLE) &&
                    head[0] == 'j'

      sortie << [head, false]
      self.curseur += 1
      self.i += 1 while mot[i] == 'l'
      self.cons_prec = 'l'
      true
    end

    # t initial fondu dans la liaison du mot précédent
    # (et toi -> etwa : le t est celui de et)
    def consonne_t_initial_en_liaison(ch, head, head_vowel)
      return unless i.zero? && ch == 't' && head[0] != 't' &&
                    (head_vowel || head.match?(PHONEME_GLIDE))

      self.i += 1
      true
    end

    # la tête est le phone attendu (aussi wagon -> vagɔ̃, et dévoisement
    # final : Austerlitz -> ...lits)
    def consonne_correspond(ch, head, exp)
      return unless head[0] == exp || (ch == 'w' && head[0] == 'v') ||
                    (i == n - 1 && ASSOURDISSEMENT_FINAL[ch] == head[0])

      sortie << [head, false]
      self.curseur += 1
      self.i += 1
      self.cons_prec = ch
      true
    end

    # liaison d'une consonne finale devant une voyelle (les amis -> lezami,
    # fronts étoilés -> fʁɔ̃zetwal, quand il -> kɑ̃til, grand ami, neuf ans
    # -> nœvɑ̃...)
    # pluriel en -es : le e muet est prononcé avant la liaison
    # (« nouvelles amours » -> nu-vɛ-lə-za-muʁ) — sauf en mode
    # contemporain pour les non-déterminants (règle 1.3, pluriels)
    def consonne_liaison_finale(ch, head)
      return unless suivant_vocalique && mot[i..].to_s.match?(/[sdzgbf]\z/) &&
                    head[0] == LIAISON_FINALE[mot[i..][-1].to_s]

      sortie << [SCHWA, true] if mot[i..].to_s.end_with?('es') &&
                                 Scansion.pluriel_e_muet?(mot) &&
                                 !pluriel_es_ignore?
      sortie << [head, false]
      self.curseur += 1
      self.i = n
      self.cons_prec = ch
      true
    end

    # liaison d'un -st / -x final devant une voyelle (est autre -> ɛtotʁ)
    def consonne_liaison_st_x(ch, head)
      return unless suivant_vocalique && mot[i..].to_s.match?(/\A(?:n?sts?|x)\z/) &&
                    head[0] == 't'

      sortie << [head, false]
      self.curseur += 1
      self.i = n
      self.cons_prec = ch
      true
    end

    # liaison r supprimée par espeak-ng (aimer encore -> ɛ-meʁ-ɑ̃) ; ôtée
    # ensuite devant une pause ou après un déterminant (oter_r_restaure)
    def consonne_liaison_r(ch, head)
      return unless i == n - 1 && ch == 'r' && suivant_vocalique && head[0] != 'ʁ'

      sortie << ['ʁ', true]
      self.i += 1
      true
    end

    # le reste de la suite voyelle appartient au mot précédent
    # (fragment d'apostrophe : c' est -> se|ɛ) : on l'émet ici pour que
    # le curseur avance au-delà de la suite et que la terminaison muette
    # puisse correspondre
    def consonne_suite_fragment(head)
      return unless fragment_prec && coupe_serie && mot[i..].to_s.size >= 2 &&
                    head[0].match?(PHONEME_VOYELLE) &&
                    Scansion.finale_muette_depuis?(mot, i) &&
                    segs[curseur + 1] &&
                    !segs[curseur + 1][0].match?(PHONEME_VOYELLE) &&
                    Scansion.consonne_attendue(mot[i..][-1], nil) == segs[curseur + 1][0]

      sortie << [head, false]
      self.curseur += 1
      self.voyelle_prec = true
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
    def consonne_voyelle_nasale(ch, head)
      # n/m fermant : fin de mot muette (NB : depuis i+1, pas i — soyons,
      # diligently...) ou consonne (croyance, prévoyante : -oyan- -> waj-ɑ̃)
      # une nasale s'écrit voyelle + n/m : le 2e m de « comment » n'en ferme
      # pas (sinon « ent » restait seul et restaurait un ə : kɔ-mɑ̃-ə)
      return unless %w[n m].include?(ch) && head.match?(/̃/) &&
                    head[0].match?(/[ɑɛɔœ]/) && i.positive? && Scansion.lettre_voyelle?(mot[i - 1]) &&
                    (mot[(i + 1)..].to_s.match?(FINALES_MUETTES) ||
                     (mot[i + 1] && !Scansion.lettre_voyelle?(mot[i + 1]) && mot[i + 1] != 'h'))

      units = head.scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/o)
      if suivant_vocalique && units.size > 1
        sortie << [units.first, false]
        segs[curseur] = units[1..].join
        self.coupe_serie = true
        self.i = n
      else
        sortie << [head, false]
        self.curseur += 1
        self.i += 1
      end
      true
    end

    # terminaison muette quel que soit le segment suivant (et, tables,
    # dont, fronts, coups...) : les lettres restantes ne sont pas prononcées
    def consonne_finale_muette
      return unless Scansion.finale_muette_depuis?(mot, i)

      self.i = n
      true
    end

    # consonne redoublée prononcée une seule fois (belle, bonne, mettra...)
    def consonne_double(ch)
      return unless i.positive? && mot[i - 1] == ch

      self.i += 1
      self.cons_prec = ch
      true
    end
  end

  class << self
    # -- petits prédicats sur les lettres (partagés avec Aligneur) ------

    # @private
    def lettre_voyelle?(ch) = ch.to_s.match?(LETTRE_VOYELLE)

    # @private
    def finale_muette_depuis?(word, i)
      word[i..].to_s.match?(FINALES_MUETTES) || (word[i..].to_s.match?(/\Als?\z/) && L_FINAL_MUET.include?(word))
    end

    # @private
    def finale_e_muet?(word, i) = word[(i + 1)..].to_s.match?(FINALE_E_MUET)
    # @private
    def finale_ent?(word, i) = word[(i + 1)..].to_s.match?(FINALE_ENT)

    # Forme courte : word[i] est un e muet quasi final devant un mot suivant
    # à initiale vocalique, la tête n'est pas un schwa prononcé, et le mot a
    # déjà une voyelle à lui. Sert à empêcher un tel e de consommer le segment
    # voyelle de tête (la voyelle appartient au mot suivant).
    # Le e de « -et(s) » (stylet, poignet, remet) n'est pas muet : le ɛ en
    # tête est le sien (remet à -> ʁəmɛ-ta), même quand espeak-ng l'a fondu
    # avec la voyelle du mot suivant en une seule suite (stylet infondable
    # -> « ɛɛ̃ »).
    # @private
    def e_final_avant_voyelle?(word, i, head, out, suivant_vocalique)
      word[i] == 'e' && suivant_vocalique && head[0] != SCHWA &&
        finale_e_muet?(word, i) &&
        # e après une lettre voyelle devant la consonne de liaison
        # (philosophies orientales -> fi-zo) : jamais prononcé — sauf après
        # gu/qu, où le u est muet (langues anciennes)
        !(i.positive? && lettre_voyelle?(word[i - 1]) && !word[0...i].end_with?('gu', 'qu') &&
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
    # mettre) : la branche -Cr- de avancer_voyelle (e_apres_groupe_cr) décide
    # seule de leur e — muet, ou prononcé devant r, une labiale ou un h
    # aspiré (sombre héros -> sɔ̃-bʁə-e-ʁo, voir re_e_garde_devant?) ;
    # EXCEPTIONS_E_PRONONCE (voir cr_e_prononce?) est exempté.
    # @private
    def e_final_elidable?(word, i, head, out, suivant_vocalique, mot_suivant, dierese = false)
      return false unless e_final_avant_voyelle?(word, i, head, out, suivant_vocalique)
      return false if mot_suivant && glide_y?(mot_suivant) # pas d'élision devant /j/
      # un e FINAL en -Cr- (sombre, mettre — terminaison vide/x, PAS avant un
      # s muet) n'est jamais restauré comme élision : la branche -Cr- de
      # avancer_voyelle s'en charge (muet, ou prononcé devant r/labiale/h aspiré). Les mots en -es (propres airs ->
      # pʁɔ-pʁə-zɛʁ) gardent leur e via la règle 1.3. EXCEPTIONS_E_PRONONCE
      # (voir cr_e_prononce?) exempté.
      return false if cr_e_final_muet?(word, i, dierese)
      return false if %w[e ɛ].include?(head[0]) && !head.match?(/̃/) &&
                      mot_suivant.to_s.match?(INITIALE_VOYELLE)

      true
    end

    # e muet + s/x final (pluriel : « âmes », « nouvelles », « tables ») :
    # devant un mot à initiale vocalique, le e est PRONONCÉ avec liaison
    # du s (« nouvelles amours » -> nu-vɛ-lə-za-muʁ) — l'élagage ne le retire pas.
    # @private
    def pluriel_e_muet?(word)
      w = word.to_s.downcase
      return false unless w.match?(/e[sx]\z/)

      stem = w[0...-2]
      l = stem[-1].to_s
      l.match?(/[bcdfghjklmnpqrstvwxz]/) || stem.end_with?('qu', 'gu')
    end

    # « u » que seul le re-scan ciblé scinde : devant a/e/ê interne (suaves,
    # actuel, tuer) ou devant le « i » de la famille de « ruine »
    # (UI_DIERESE_CLASSIQUE).
    # @private
    def u_dierese_ciblee?(mot, i) =
      mot[i + 1].to_s.match?(/[aeê]/) || (mot[i + 1] == 'i' && mot.match?(UI_DIERESE_CLASSIQUE))

    # « y » après consonne ou h, que la diérèse peut scinder comme un « i »
    # (hyacinthe, hyène) ; pas après voyelle (voyage) ni en tête de mot (yeux).
    # @private
    def y_scindable?(mot, i, ch)
      ch == 'y' && i.positive? && !lettre_voyelle?(mot[i - 1])
    end

    # Lecture de base du mode contemporain (scander_ligne) : le -es pluriel d'un
    # nom/adjectif ne garde PAS son e de liaison devant une voyelle
    # (« jambes ouvertes » -> ʒɑ̃b-zu-vɛʁt) — sauf déterminants (« les yeux »
    # -> le-zjø, DETERMINANTS_PLURIEL_ES) ; la règle 1.2 b peut l'ajouter ensuite.
    # @private
    def pluriel_es_contemporain?(word, dierese, compter_e_muet, mots_e = nil)
      !dierese && !compter_e_muet && pluriel_e_muet?(word) &&
        !DETERMINANTS_PLURIEL_ES.include?(word.to_s.downcase) && !cr_e_prononce?(word) &&
        !(mots_e && mots_e.include?(word.to_s.downcase))
    end

    # EXCEPTIONS_E_PRONONCE, avec tolérance pour le pluriel (tonnerres).
    # @private
    def cr_e_prononce?(word)
      EXCEPTIONS_E_PRONONCE.any? { |w| word == w || ["#{w}s", "#{w}x"].include?(word) }
    end

    # « e fixe » des monosyllabes grammaticaux (le, de, me, te, se, que, ne,
    # je, ce) : schwa stable, jamais élidé devant une consonne.
    # @private
    def schwa_stable?(word)
      SCHWA_STABLE.include?(word.to_s.downcase)
    end

    # En contexte classique (dierese actif), le e final d'un mot en -Cre
    # (consonne + r + e : notre, vivre, âpre, spectre, meurtre, centre,
    # pauvre, ivre, ombre, sombre, décembre…) est COMPTÉ — no-tre, vi-vre,
    # â-pʁə, mœʁ-tʁə… En mode contemporain, la règle 1.7 en décide
    # (re_e_garde_devant?).
    # En contexte classique, le e final de tout mot en -re est COMPTÉ
    # (notre -> no-tʁə, vivre -> vi-vʁə, mais aussi -ère/-oire/-ire :
    # mère -> mè-re, chère -> chè-re, gloire -> gloi-re, terre -> ter-re…),
    # comme celui d'un mot en -ce/-ge/-que/-gue.
    # `on` = false en mode contemporain, true sinon (ou ciblage mots_re).
    # @private
    def re_prononce?(word, on)
      w = word.sub(/s\z/, '') # tolérance pour le pluriel en -s (pauvres, gloires…)
      on && (w.end_with?('re') || w.match?(/[cgq]u?e\z/))
    end

    # Règle 1.7 b, exceptions : en mode contemporain (on == false), le e final
    # d'un mot en -re/-que/-gue reste PRONONCÉ quand le mot suivant commence
    # - par une consonne, pour un vrai -Cre (consonne obstruante + r + e) :
    #   le e tombé, trois consonnes se toucheraient (« sombre nuit » ->
    #   sɔ̃-bʁə-nyi, « votre destin » -> vo-tʁə-dɛs-tɛ̃) ;
    # - par « r », après -rr- (« terre rouge » -> tɛ-ʁə-ʁuʒ ; mais « écriture
    #   ramène » -> kʁi-tyʁ-ʁa-mɛn) ;
    # - par une labiale (p b f v m), pour tout -re/-que/-gue (pas -ce/-ge) :
    #   pas de cluster ʁ/k/g + labiale (« pure merveille » -> py-ʁə-mɛʁ-vɛj,
    #   « vague pâle » -> va-gə-pal) ;
    # - par un h aspiré, qui interdit élision et enchaînement (« sombre
    #   héros » -> sɔ̃-bʁə-e-ʁo, règle 1.8).
    # Jamais devant une voyelle (élision), ni devant une pause (+paused+) :
    # « sombre, la nuit » -> sɔ̃bʁ-la-nyi, « noires, mornes » -> nwaʁ-mɔʁn.
    # @private
    def re_e_garde_devant?(word, mot_suivant, on, paused: false, parle: false)
      return false if on || paused || mot_suivant.nil?
      return false unless re_prononce?(word, true)

      nw = mot_suivant.to_s
      w = word.sub(/s\z/, '')
      return true if h_aspiré?(nw) || (!initiale_vocalique?(nw) && w.match?(/[bcdfgkptv]re\z/))
      return true if !parle && nw.match?(/\A[pbfvm]/i) && w.match?(/(?:re|[gq]ue)\z/)

      nw.match?(/\Ar/i) && w.end_with?('rre')
    end

    # word[i] est un e strictement final (terminaison vide ou x) après un
    # cluster -Cr- dont le e est muet (sombre -> sɔ̃bʁ, mettre -> mɛtʁ) —
    # SAUF EXCEPTIONS_E_PRONONCE (cr_e_prononce?) et,
    # en contexte classique, sauf les mots en -Cre comptés
    # (voir re_prononce? : notre -> no-tʁə en vers classique).
    def cr_e_final_muet?(word, i, dierese = false)
      i >= 2 && word[i - 1] == 'r' && !word[i - 2].match?(LETTRE_VOYELLE) &&
        word[(i + 1)..].to_s.match?(/\A(?:x)?\z/) && !cr_e_prononce?(word) &&
        !re_prononce?(word, dierese)
    end

    # -- phonétisation -------------------------------------------------

    # Le backend FFI, fourni par le gem phonemizer_ffi (dépendance du gem
    # scansion) : même API Phonemizer.phonemize, mais en processus, appelant
    # libespeak-ng directement. Mémoïsé comme indisponible après le premier
    # échec (gem ffi ou libespeak-ng manquants) pour ne pas retenter toute la
    # chaîne de repli à chaque mot. Seuls un chargement impossible (LoadError)
    # et un refus d'espeak-ng (Phonemizer::Error : données ou voix absentes)
    # disent que le backend manque : toute autre erreur se propage. La
    # rattraper ici prenait pour une panne l'interruption d'un appelant
    # (Timeout.timeout avec une classe d'erreur à lui), et le backend
    # restait écarté pour toute la vie du processus.
    def phonemizer_ffi(line)
      return nil if @ffi_unavailable

      require 'phonemizer_ffi'
      # marqueurs de langue gardés (nettoyer_ipa les retire) : espeak les compte
      Phonemizer.phonemize(line, language: 'fr', language_switch: :keep)
    rescue LoadError
      @ffi_unavailable = true
      nil
    rescue StandardError => e
      raise unless defined?(Phonemizer::Error) && e.is_a?(Phonemizer::Error)

      @ffi_unavailable = true
      nil
    end

    # L'API du gem phonemizer.
    # @private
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

    def phonetiser_cli_protege(line)
      phonetiser_cli(line)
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
    def phonetiser_cli(line)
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
    # « . ») dans le flux IPA, alors que mots_de() la supprime, donc un
    # segment « , » parasite casserait l'alignement. Supprime aussi les
    # caractères de largeur nulle/BOM, normalise U+0261 en g ASCII, et
    # « dé-anglicise » l'API anglaise d'espeak (ɹ→ʁ, θ→t, ð→d, ɪ→i, ʌ→a,
    # æ→a, ɒ→ɔ, ɐ→a : rythme, macbeth, punch, Piccadilly ; diphtongues :
    # voir diphtongues_a_la_francaise).
    # @private
    def nettoyer_ipa(raw, frontieres: false)
      ipa = diphtongues_a_la_francaise(raw.to_s).gsub(/\([a-z]{2,3}\)/i, '')
                                                .gsub(/[\uFEFF\u200B-\u200D\u00AD]/, '')
      ipa = ipa.strip.gsub(/\s+/, FRONTIERE) if frontieres
      # voyelles anglaises (mot lu à l'anglaise par espeak) ramenées à des
      # voyelles françaises : « əʊ » (Mohammed -> məʊhamɪd) se dit o, « ʊ » u,
      # « ɜ » œ — sans quoi la lecture affichée portait un « ʊ » que l'atelier
      # refuse dans une lecture corrigée. « ɐ » (a faible : Piccadilly ->
      # pɪkɐdɪli) se dit a ; laissé, il n'est pas une voyelle pour le compte
      # (pikɐ-di-li, une syllabe de moins) et le vers ne s'aligne pas.
      ipa.gsub(/[\sˈˌːˑ[[:punct:]]]/, '') # " ( ) _ | ‿ sont dans [[:punct:]]
         .gsub('əʊ', 'o')
         .tr('ɡɹθðɪʌæɒʊɜɐ', 'gʁtdiaaɔuœa')
    end

    # Marque d'une frontière de mot d'espeak (espeak(…, frontieres: true)).
    FRONTIERE = 'ǂ' # ni espace ni ponctuation : nettoyer_ipa la garde

    # Segments du repli (vers non aligné) : une suite de voyelles ne traverse
    # pas une frontière de mot d'espeak. Sans cela « few abstrait » donnait
    # la suite « ua » (fjuː + abstʁɛ), comptée pour une syllabe. Un schwa
    # final devant un mot à initiale vocalique s'élide (espeak écrit
    # « quelque armoire » kɛlkə aʁmwaʁ).
    def segments_repli(line)
      segs = segments(espeak(line, frontieres: true))
      segs.each_with_index.reject do |s, k|
        s == FRONTIERE ||
          (s == SCHWA && segs[k + 1] == FRONTIERE && segs[k + 2].to_s.match?(/\A#{PHONEME_VOYELLE.source}/o))
      end.map(&:first)
    end

    # Découpe l'IPA brute en segments suite-de-voyelles / consonne.
    # @private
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

    # @private
    def consonne_attendue(ch, nxt)
      case ch
      when 'c' then VOYELLES_ADOUCISSANTES.include?(nxt) ? 's' : 'k'
      when 'g' then VOYELLES_ADOUCISSANTES.include?(nxt) ? 'ʒ' : 'g'
      when 'ç' then 's'
      when 'h' then nil
      else LETTRES_CONSONNES[ch]
      end
    end

    # Aligne un mot orthographique sur segs à partir de curseur.
    # suivant_vocalique : si le mot suivant commence par une voyelle (ou un
    # h muet), ce qui indique qu'espeak-ng a élidé un schwa final.
    # Renvoie [sortie, curseur, marques] avec des paires [phone, restauré ?]
    # et, pour chacune, les lettres [début, fin exclue] du mot qui l'écrivent ;
    # ou nil quand le mot ne peut pas être aligné sûrement.
    # +options+ : les options d'alignement de scander_ligne
    # (OPTIONS_ALIGNEUR), absentes = valeur par défaut.
    def aligner_mot(mot, segs, curseur, suivant_vocalique: false, mot_suivant: nil,
                    fragment_prec: false, indice: nil, **options)
      a = Aligneur.new(mot: mot, segs: segs, sortie: [], marques: [], i: 0, curseur: curseur,
                       n: mot.size, cons_prec: nil, voyelle_prec: false,
                       coupe_serie: false, suivant_vocalique: suivant_vocalique,
                       mot_suivant: mot_suivant, fragment_prec: fragment_prec, indice: indice,
                       **OPTIONS_LIGNE.slice(*OPTIONS_ALIGNEUR), **options.slice(*OPTIONS_ALIGNEUR))
      a.derouler ? [a.sortie, a.curseur, a.marques] : nil
    end

    # -- scansion ------------------------------------------------------

    # Initial voyelle phonétique : commence par une lettre voyelle, ou par h
    # suivi d'une voyelle (le h est toujours muet en français, muet ou aspiré,
    # donc le mot commence quand même par un SON voyelle : hasard -> /azaʁ/).
    # Sert au découpage des suites / aux frontières (au hasard -> o-a-zaʁ).
    # « y » suivi d'une voyelle = glide /j/ (Yosen, yeux) : initiale
    # CONSONANTIQUE pour l'élision (peintre Yosen -> pein-tʁə, pas d'élision),
    # mais la liaison d'une consonne finale du mot précédent peut avoir lieu
    # (les yeux -> le-zjø ; pas « des yachts » -> de-jɔts, règle 1.11).
    # @private
    def glide_y?(word)
      w = word.to_s.downcase
      w[0] == 'y' && w[1].to_s.match?(LETTRE_VOYELLE)
    end

    # Initiale prenant la liaison (voyelle, h muet, ou y-glide).
    def liaison_initiale?(word)
      initiale_vocalique?(word) || glide_y?(word)
    end

    # @private
    def initiale_vocalique?(word)
      first = word[0].to_s
      # « y » suivi d'une voyelle est le glide /j/ (CONSONNE) : Yosen, yacht,
      # yeux commencent par un son consonantique — pas d'élision devant eux
      return false if first == 'y' && word[1].to_s.match?(LETTRE_VOYELLE)
      return true if first.match?(LETTRE_VOYELLE)

      first == 'h' && word[1].to_s.match?(LETTRE_VOYELLE)
    end

    # h aspiré (petite liste, familles par préfixe) : bloque élision/liaison.
    # @private
    def h_aspiré?(word)
      return false unless word[0].to_s == 'h' && word[1].to_s.match?(LETTRE_VOYELLE)

      H_ASPIRÉ.any? { |h| word == h || word.start_with?(h) }
    end

    # L'élision/la liaison a lieu devant une voyelle ou un h MUET — jamais
    # devant un h aspiré (« le hasard » n'élide pas, « l'homme » élide).
    # @private
    def elide_devant?(word) = initiale_vocalique?(word) && !h_aspiré?(word)

    def mots_de(line)
      line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ').gsub(/['’-]/, ' ')
          .scan(/[a-zà-ÿœ]+/u)
    end

    # Pour chaque mot de la ligne, indique s'il est attaché au précédent par
    # un trait d'union (dis-je, est-ce, prends-le, le t euphonique d'aime-t-il).
    # @private
    def marques_trait_union(line, words)
      toks = line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ').scan(/([^a-zà-ÿœ]*)([a-zà-ÿœ]+)/u)
      toks.map { |lead, _w| lead.end_with?('-') }.first(words.size)
    end

    # Pour chaque mot de la ligne, indique s'il est directement suivi d'une
    # pause graphique (. , ; : ! ? … — –, ou un tiret entre espaces). Le e muet
    # d'un tel mot n'est pas compté (rêche, -> ʁɛʃ), comme en fin de vers.
    # @private
    def marques_pause(line, words)
      toks = line.downcase.gsub(/&[a-zA-Z#0-9]+;/, ' ')
                 .scan(/([a-zà-ÿœ]+)([^a-zà-ÿœ]*)/u)
      flags = toks.map { |_w, tail| tail.match?(/[.,;:!?…—–]|\s-(?:\s|\z)/) }
      flags.fill(false, words.size...flags.size) if flags.size < words.size
      flags.first(words.size)
    end

    # Mètre dominant du contexte (vers voisins) — voir Scansion::Classique
    # (metre_du_contexte, ligne_auto, tirer_vers_metre). Sert en mode contemporain
    # au tirage vers le mètre (règle 3.1).
    def metre_du_contexte(counts, idx, window: 5, threshold: 0.7)
      Classique.metre_du_contexte(counts, idx, window: window, threshold: threshold)
    end

    # Détection du régime d'un texte (mode :auto) : :classique ou
    # :contemporain — voir Scansion::Classique.detecter_mode. La 1re passe
    # compte l'e muet (comptage classique) pour mesurer les longueurs et
    # extraire les rimes de fin de vers (clés de rime strictes).
    # @param lines [Array<String>] les vers du poème
    # @param cache [Hash, nil] cache partagé optionnel (sinon
    #   Scansion.cache_pour)
    # @return [Symbol] :classique ou :contemporain
    def detecter_mode(lines, cache: nil)
      detecter_mode_depuis(premiere_passe(lines, cache_pour(cache)))
    end

    # 1re passe (e muet compté, sans diérèse) : un Resultat aligné par ligne,
    # nil pour les lignes vides ou non alignées. Partagée par detecter_mode et
    # traiter_lignes pour que les deux détectent le régime de la même façon.
    def premiere_passe(lines, cache)
      lines.map do |l|
        next nil if l.strip.empty?

        r = scander_ligne(l, dierese: false, cache: cache, compter_e_muet: true, pause_e: true)
        r.aligne ? r : nil
      end
    end

    # Régime d'après une 1re passe (longueurs ET rimes de fin de vers).
    def detecter_mode_depuis(results)
      counts = results.map { |r| r&.syllabes }
      keys = results.map { |r| r && Classique.cle_rime(r) }
      Classique.detecter_mode(counts, keys: keys)
    end

    # Résultat d'une lecture IMPOSÉE (transcription corrigée à la main) :
    # +phones+ = syllabes séparées par « - » (« | » et « / » séparent aussi) ;
    # « ˈ », « ˌ » et espaces sont ignorés. Pas d'étendues de mots ni de graphies : la couche
    # accents rapproche alors mots et syllabes par leur IPA (repli).
    # @param line [String] le vers
    # @param phones [String] ex. « la-bɛl-tabl »
    # @return [Scansion::Resultat]
    # @private
    def resultat_impose(line, phones)
      syls = phones.to_s.gsub(%r{\s*[|/]\s*}, '-').gsub(/[ˈˌ'\s]/, '').split('-').reject(&:empty?)
      Resultat.new(texte: line, brut: syls.join, phones: syls.join('-'), syllabes: syls.size, aligne: true,
                   dierese: 0, etendues_mots: nil, graphies: nil)
    end

    REGISTRES = %i[soutenu parle].freeze

    # Registre d'un poème contemporain : :soutenu (défaut) ou :parle (e
    # caducs qui tombent davantage, voir 1.2 c).
    def valider_registre!(registre)
      return if REGISTRES.include?(registre)

      raise ArgumentError, "registre inconnu : #{registre.inspect} (attendu : :soutenu, :parle)"
    end

    # Lève ArgumentError si +mode+ n'est pas un régime résolu.
    def valider_mode!(mode)
      return if %i[classique contemporain].include?(mode)

      raise ArgumentError,
            "mode inconnu : #{mode.inspect} (attendu : :auto, :classique, :contemporain)"
    end

    # Mots candidats à un « +1 » en mode classique — voir Scansion::Classique.
    def mots_candidats_plus_un(line) = Classique.mots_candidats_plus_un(line)

    # Point d'entrée public. Le régime se choisit par `mode` :
    #
    # - :auto (défaut) — détection du régime sur la 1re passe (voir
    #   Scansion.detecter_mode) : pour une ligne seule, :classique si son
    #   compte (e muet compté) tombe sur un mètre pair [6, 8, 10, 12],
    #   :contemporain sinon.
    # - :classique — 1re passe avec l'e muet compté devant une consonne,
    #   puis re-scan vers un mètre pair [6, 8, 10, 12] si le vers est hors
    #   mètre (diérèse globale + e des -re comptés, e devant pause,
    #   puis ciblage mot à mot) — Scansion::Classique.ligne_auto. Priorité
    #   aux longueurs de vers classiques paires, à la césure et aux accents
    #   de groupe. Aucun tirage 3.2.
    # - :contemporain — e caduc compté ou non selon la règle 1.2 b, qui dit
    #   aussi les seules diérèses (« u », « ou » ; Scansion::ECaduc). Pour un
    #   poème entier s'y ajoutent le tirage vers le mètre des vers voisins
    #   (3.1, traiter_lignes) et celui du poème (3.2, Scansion::Rythme, dans
    #   Accents.analyser_lignes).
    #
    # @param line [String] un vers (ou une ligne de texte)
    # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
    # @param cache [Hash, nil] cache partagé optionnel (voir traiter_lignes) :
    #   chaque paire (ligne, options) n'est scannée — et espeak-ng relancé —
    #   qu'une fois
    # @return [Scansion::Resultat] résultat de la scansion
    # +cible+, +dominant+ : longueur visée en mode classique (voir Classique.ligne_auto).
    def traiter_ligne(line, mode: :auto, cache: nil, registre: :soutenu, cible: nil, dominant: nil)
      valider_registre!(registre)
      parle = registre == :parle
      if mode == :auto
        r0 = scander_ligne(line, dierese: false, cache: cache, compter_e_muet: true, pause_e: true)
        mode = Classique.detecter_mode([r0.aligne ? r0.syllabes : nil])
      end
      valider_mode!(mode)

      classique = (mode == :classique)
      # la 1re passe garde le comptage classique de l'e muet devant consonne
      # en mode classique (sinon elle pourrait tomber sur 10 et arrêter là) ;
      # en mode contemporain, l'e muet n'est pas compté ici : ECaduc,
      # plus bas, ajoute ceux de la règle 1.2 b.
      r = scander_ligne(line, dierese: false, cache: cache,
                              compter_e_muet: classique, pause_e: classique, parle: parle && !classique)
      # mode classique : re-scan vers un mètre pair si hors mètre
      # (diérèses, e des -re, ciblage mot à mot) ; la pause ne fait pas
      # taire le e (pause_e, règle 1.5 a)
      r = Classique.ligne_auto(line, r, cache: cache, cible: cible, dominant: dominant) if classique
      # mode contemporain : e caduc et diérèse u de la règle 1.2 b
      r = ECaduc.appliquer(line, r, cache: cache, parle: parle) unless classique
      r
    end

    # Point d'entrée par lot. Le régime se choisit par `mode` pour TOUT le
    # texte — :auto (défaut) détecte le régime sur une 1re passe (voir
    # Scansion.detecter_mode : mètres pairs ou motif de longueurs, et rimes ->
    # :classique), ou :classique / :contemporain explicitement (cas limites).
    #
    # En mode contemporain, la règle 3.1 s'applique (Scansion::Classique
    # .tirer_vers_metre) : un vers hors mètre [6,8,10,12] est re-scanné avec l'e
    # caduc compté quand les vers voisins ont un mètre dominant M
    # (metre_du_contexte), retenu si le résultat fait exactement M —
    # « les gouttes du dernier envol » -> 8 dans un poème d'octosyllabes.
    #
    # @param lines [Array<String>] les vers du poème
    # @param mode [Symbol] :auto (défaut), :classique ou :contemporain
    # @param cache [Hash, nil] cache partagé optionnel (aussi réutilisé par la
    #   couche accents pour le tirage contemporain, règle 3.2)
    # @param lier_les_vers [Boolean] liaison d'un vers au suivant (règle 1.13) ;
    #   false pour la couche accents, qui l'ajoute après son tirage 3.2
    # @return [Array<Scansion::Resultat>] un résultat par ligne (dans l'ordre)
    def traiter_lignes(lines, mode: :auto, cache: nil, registre: :soutenu, lier_les_vers: true)
      cache = cache_pour(cache)
      first = premiere_passe(lines, cache)
      counts = first.map { |r| r&.syllabes }
      # même détection que Scansion.detecter_mode (longueurs + rimes), pour que
      # la couche accents, qui la rappelle, voie le même régime
      mode = detecter_mode_depuis(first) if mode == :auto
      valider_mode!(mode)
      # vers mesuré à motif de longueurs (strophes à mètres mêlés, mètre
      # impair) : chaque vers vise la longueur de sa position dans le motif
      cibles = mode == :classique ? Classique.cibles_du_schema(counts) : []
      # poème isométrique : un vers court d'une ou deux syllabes vise ce mètre
      dominant = mode == :classique ? Classique.metre_dominant(counts) : nil
      lus = lines.each_with_index.map do |l, i|
        r = traiter_ligne(l, mode: mode, cache: cache, registre: registre, cible: cibles[i],
                             dominant: cibles[i] ? nil : dominant)
        # règle 3.1 (Scansion::Classique) : mode contemporain, registre
        # soutenu seulement — vers régulier hors mètre tiré vers le mètre
        # dominant M voisin
        if mode == :contemporain && registre == :soutenu && r.aligne && !METRES.include?(r.syllabes)
          r = Classique.tirer_vers_metre(l, counts, i, cache: cache) || r
        end
        r
      end
      return lus unless lier_les_vers

      # liaison d'un vers au suivant (règle 1.13, liaison_de_vers.rb)
      sons = liaisons_de_vers(lines, lus, parle: registre == :parle && mode == :contemporain)
      lus.each_with_index.map { |r, i| avec_liaison_initiale(r, sons[i]) }
    end

    # Options de scander_ligne et leurs valeurs par défaut (l'ordre fait la
    # clé du cache) ; OPTIONS_ALIGNEUR : celles que l'aligneur reçoit.
    OPTIONS_LIGNE = { dierese: false, mots_dierese: nil, mots_re: nil, mots_ent: nil,
                      pause_e: false, compter_e_muet: false, mute_e_words: nil, mots_e: nil,
                      elide_words: nil, parle: false, dierese_u_seule: false,
                      mots_lies: nil, mots_delies: nil, indices_e: nil, indices_e_elagage: nil }.freeze
    OPTIONS_ALIGNEUR = %i[dierese mots_dierese mots_re mots_ent compter_e_muet mots_e
                          dierese_u_seule indices_e].freeze

    # Enveloppe mémoïsante autour de calculer_scansion : avec un cache partagé
    # (voir traiter_lignes, Scansion::CacheLignes), chaque ligne n'est
    # calculée — et espeak-ng relancé — qu'une fois par jeu d'options et par
    # lecture des nombres (Nombres.lecture, qui change le texte lu).
    #
    # Ciblage mot à mot, indépendant du régime :
    # - mots_dierese: [mots] (avec dierese: false) — diérèse sur ces seuls
    #   mots, sans compter les e muets du vers ;
    # - dierese_u_seule: true — avec mots_dierese, seules les diérèses
    #   « u »/« ou » + voyelle (pas « i »/« y » : situation -> si-ty-a-sjɔ̃) ;
    # - mots_e: [mots] — e final de ces seuls mots compté devant consonne,
    #   jusque dans l'aligneur (-es pluriel non déterminant, -Cre compris).
    # mute_e_words n'agit qu'à l'élagage (plus utilisé dans le gem : le tirage 3.2
    # passe par indices_e_elagage) : le -es pluriel non déterminant n'y retrouve
    # pas son e.
    # - elide_words: [mots] — e final de ces mots en -es élidé devant une
    #   voyelle (licence classique : Jean-Jacques au, certes ! il ; re-scan
    #   classique 3.4 c).
    # - mots_lies: [mots] / mots_delies: [mots] — liaison de ces mots imposée
    #   ou ôtée devant le mot suivant (voir forcer_liaisons) ; le compte de
    #   syllabes ne change pas.
    # - indices_e: [positions] — comme mots_e, mais pour ces seules
    #   occurrences (position dans mots_de) : un mot répété garde ailleurs sa
    #   lecture (e caduc 1.2 b) ; indices_e_elagage: [positions] — comme
    #   mute_e_words, par occurrence (tirage 3.2).
    # Options inconnues : ArgumentError, comme un mot-clé inconnu.
    def scander_ligne(line, cache: nil, **options)
      inconnues = options.keys - OPTIONS_LIGNE.keys
      raise ArgumentError, "option(s) inconnue(s) : #{inconnues.join(', ')}" unless inconnues.empty?

      opts = OPTIONS_LIGNE.merge(options)
      opts[:mots_e] = opts[:mots_e]&.map(&:downcase)
      return calculer_scansion(line, **opts) unless cache

      # clé figée : ni la ligne ni les listes de mots de l'appelant ne
      # peuvent la changer après coup (le cache peut survivre à l'appel)
      key = [-line, Nombres.lecture, *opts.values.map { |v| v.is_a?(Array) ? v.dup.freeze : v }].freeze
      cache[key] || (cache[key] = calculer_scansion(line, **opts))
    end

    # +opts+ : les options de scander_ligne (toutes présentes)
    # @private
    def calculer_scansion(line, **opts)
      # normalise une fois pour que mots_de et espeak voient les mêmes lettres
      clean = normaliser_entree(line)
      words = mots_de(clean)
      if words.empty?
        return Resultat.new(texte: line, brut: '', phones: '',
                            syllabes: 0, aligne: true, dierese: 0, graphies: [])
      end

      raw = espeak(clean)
      segs = segments(raw)
      words_out = aligner_ligne(words, segs, opts)
      unless words_out
        # repli sûr : sortie brute d'espeak, sans restauration
        segs = segments_repli(clean)
        return Resultat.new(texte: line, brut: raw, phones: marquer_syllabes(segs),
                            syllabes: compter_syllabes(segs), aligne: false, dierese: 0)
      end

      paused = marques_pause(clean, words)
      hyphened = marques_trait_union(clean, words)
      glide_pronom_y(words_out, words, paused, opts)
      liaison_inversion(words_out, hyphened)
      elaguer_schwas_restaures(words_out, paused, opts, hyphened)
      geminer_prefixe_in(words_out)
      oter_r_restaure(words_out, words, paused)
      lier_mots_en_ant(words_out, words, paused, opts)
      forcer_liaisons(words_out, words, paused, opts)
      flat, barriers, noyaux = aplatir_mots(words_out, words, paused)
      phones = marquer_syllabes(flat, barriers, noyaux)
      Resultat.new(texte: line, brut: raw, phones: phones,
                   syllabes: compter_syllabes(flat, barriers, noyaux), aligne: true,
                   dierese: compter_dierese(words_out),
                   etendues_mots: etendues_mots_pour(words, flat, barriers, noyaux),
                   graphies: Graphies.de_ligne(line, phones, words, words_out))
    end

    # Aligne chaque mot sur les segments d'espeak, dans l'ordre. Renvoie
    # [{ word:, pairs: [[phone, restauré?], ...] }, ...], ou nil si un mot ne
    # s'aligne pas ou si des segments restent non consommés.
    def aligner_ligne(words, segs, opts)
      words_out = []
      cursor = 0
      words.each_with_index do |w, k|
        res = aligner_mot(w, segs, cursor,
                          suivant_vocalique: liaison_initiale?(words[k + 1].to_s),
                          mot_suivant: words[k + 1],
                          fragment_prec: k.positive? &&
                            %w[c j l d n s t m qu].include?(words[k - 1]),
                          indice: k, **opts)
        return nil if res.nil?

        words_out << { word: w, pairs: res[0], tags: res[2] }
        cursor = res[1]
      end
      cursor == segs.size ? words_out : nil
    end

    # elide_words (licence classique) : un -es dont le s fait liaison
    # (Athènes et -> a-tɛ-nə-z…) perd son ə, la liaison reste.
    def elider_avant_liaison(wout, mot_suivant, opts)
      pairs = wout[:pairs]
      return unless opts[:elide_words]&.include?(wout[:word]) && pairs.size >= 2 &&
                    pairs[-2][0] == SCHWA && pairs.last[0] != SCHWA && elide_devant?(mot_suivant)

      [pairs, wout[:tags]].each { |a| a.delete_at(-2) }
    end

    # Règle 1.10 : un -te devant le t euphonique garde son e, pour ne pas
    # géminer le t (existe-t-il -> ɛg-zis-tə-til, chante-t-elle) ; ailleurs
    # le e reste muet (aime-t-il -> ɛm-til).
    def t_euphonique_geminee?(word, mot_suivant) = mot_suivant == 't' && word.to_s.match?(/te\z/)

    # Règle 1.11 b, mode contemporain : le pronom « y » devant un mot à
    # initiale vocalique, sans pause, est le glide /j/ (il y a -> il-ja, j'y
    # allais -> ʒja-lɛ). En classique (passes à pause_e) et en diérèse, il
    # reste voyelle (il y a -> il-i-a, 3 syllabes).
    def glide_pronom_y(words_out, words, paused, opts)
      return if opts[:pause_e] || opts[:dierese]

      words_out.each_with_index do |w, k|
        next unless w[:word].casecmp?('y') && w[:pairs] == [['i', false]] && !paused[k] &&
                    initiale_vocalique?(words[k + 1].to_s)

        w[:pairs] = [['j', false]]
      end
    end

    # Sujet inversé (il, elle, on, ils, elles après un trait d'union) : la
    # liaison du t ou du d final est obligatoire (vient-il -> vjɛ̃-til,
    # prend-on -> pʁɑ̃-tɔ̃, que dit-elle) ; espeak la perd une fois le trait
    # d'union ôté. Après « on » inversé, pas de liaison en n (devient-on
    # éditeur -> də-vjɛ̃-tɔ̃-e-di-tœʁ). Modifie words_out en place.
    PRONOMS_INVERSES = %w[il elle on ils elles].freeze

    def liaison_inversion(words_out, hyphened)
      words_out.each_with_index do |w, k|
        next unless k.positive? && hyphened[k] && PRONOMS_INVERSES.include?(w[:word])

        prec = words_out[k - 1]
        if prec[:word].match?(/[td]\z/) && prec[:pairs].last && prec[:pairs].last[0] != 't'
          # -ent muet devant la liaison (viennent-ils -> vjɛn-til)
          [prec[:pairs], prec[:tags]].each(&:pop) if prec[:word].end_with?('ent') && prec[:pairs].last[0] == SCHWA
          prec[:pairs] << ['t', false]
          prec[:tags] << [prec[:word].size - 1, prec[:word].size]
        end
        next unless w[:word] == 'on' && w[:pairs].last == ['n', false] && words_out[k + 1] && !hyphened[k + 1]

        [w[:pairs], w[:tags]].each(&:pop)
      end
    end

    # Élagage de scansion des schwas finaux restaurés par l'aligneur
    # (voir retirer_schwa_final?). Modifie words_out en place.
    def elaguer_schwas_restaures(words_out, paused, opts, hyphened = [])
      words_out.each_with_index do |w, k|
        if opts[:parle]
          elaguer_e_internes(w)
        elsif e_ement_muet?(w[:word], opts)
          elaguer_e_internes(w, sauf_geminee: true)
        end
        pairs = w[:pairs]
        mot_suivant = (words_out[k + 1] || {})[:word]
        elider_avant_liaison(w, mot_suivant, opts)
        next unless pairs.last && pairs.last[0] == SCHWA

        enclitique = hyphened[k] && w[:word] != 'le'
        [pairs, w[:tags]].each(&:pop) if retirer_schwa_final?(w[:word], mot_suivant, paused[k], opts,
                                                              indice: k, enclitic: enclitique, t_lie: hyphened[k + 1])
      end
    end

    # Registre parlé (1.2 c) : un e interne restauré tombe entre une voyelle
    # suivie d'une seule consonne et une consonne suivie d'une voyelle du
    # même mot (samedi -> sam-di, parfaitement -> paʁ-fɛt-mɑ̃, boulevard ->
    # bul-vaʁ) ; un e en début de mot (redémarre) ou après deux consonnes
    # (vendredi) reste. Modifie +wout+ en place.
    # +sauf_geminee+ : le e reste entre deux consonnes identiques
    # (mêmement -> mɛ-mə-mɑ̃), comme le e final (1.2 b).
    def elaguer_e_internes(wout, sauf_geminee: false)
      pairs = wout[:pairs]
      voyelle = ->(k) { k >= 0 && pairs[k] && pairs[k][0].match?(PHONEME_VOYELLE) }
      (pairs.size - 2).downto(2) do |j|
        next unless pairs[j] == [SCHWA, true] && !voyelle.call(j - 1) && voyelle.call(j - 2) &&
                    !voyelle.call(j + 1) && ((j + 2)...pairs.size).any? { |k| voyelle.call(k) }
        next if sauf_geminee && pairs[j - 1][0] == pairs[j + 1][0]

        [pairs, wout[:tags]].each { |a| a.delete_at(j) }
      end
    end

    # Vers contemporain, registre soutenu (1.2 b) : le e interne d'un mot en
    # -ement(s) tombe comme en registre parlé (seulement -> søl-mɑ̃,
    # tellement -> tɛl-mɑ̃ ; justement garde le sien, après deux consonnes).
    # Le vers classique (pause_e ou compter_e_muet) le garde.
    def e_ement_muet?(word, opts)
      !opts[:pause_e] && !opts[:compter_e_muet] && word.to_s.match?(/ements?\z/i)
    end

    # Le schwa final restauré de +word+ tombe-t-il ?
    def retirer_schwa_final?(word, mot_suivant, paused, opts, enclitic: false, indice: nil, t_lie: true)
      dierese = opts[:dierese]
      pause_e = opts[:pause_e]
      compter_e_muet = opts[:compter_e_muet]
      pronounced = e_final_prononce?(word, mot_suivant, paused, opts, indice, t_lie: t_lie)

      # fin de vers : e muet non compté — sauf le e fixe d'un monosyllabe
      # écrit seul, sa seule voyelle (« de ce que » -> də-sə-kə, « ni de »
      # -> ni-də) ; postposé par un trait d'union, il tombe (« serait-ce »
      # -> sə-ʁɛs, « aurais-je » -> o-ʁɛʒ). « dis-le » garde le sien.
      return !schwa_stable?(word) || enclitic if mot_suivant.nil?
      # élision devant une voyelle / un h muet (sauf pluriel -es/-eux : e
      # prononcé) — lecture de base du mode contemporain (ECaduc peut rendre le e
      # ensuite, règle 1.2 b) : le -es pluriel non déterminant ne garde pas son e
      # de liaison (« jambes ouvertes » -> ʒɑ̃b-zu-vɛʁt)
      # Mode contemporain : un monosyllabe à e stable écrit en entier devant
      # une voyelle ne s'élide pas, c'est un hiatus (« c'est ce à quoi » ->
      # sɛ-sə-a-kwa, « prends-le avec » -> pʁɑ̃-lə-a ; règle 1.3) — sauf
      # le pronom postposé par un trait d'union, qui s'élide (« dis-je à »
      # -> di-ʒa, « est-ce encore » -> ɛ-sɑ̃).
      return false if elide_devant?(mot_suivant) && schwa_stable?(word) && !pause_e && !enclitic
      if elide_devant?(mot_suivant) &&
         (!pluriel_e_muet?(word) || opts[:elide_words]&.include?(word) ||
          (!dierese && !pause_e && !compter_e_muet && !DETERMINANTS_PLURIEL_ES.include?(word)))
        return true
      end
      # devant une pause (, ; : ! ? …) ; pause_e (mode classique) : e compté, la pause ne change rien (règle 1.5 a).
      # Un monosyllabe à e stable (que, le, de) garde le sien : « Si bien
      # que, par moments » -> si-bjɛ̃-kə-paʁ.
      return true if paused && !pronounced && !pause_e && !schwa_stable?(word)
      # devant un h aspiré, ni élision ni enchaînement : le e final se dit,
      # quel que soit le régime (une haute idée -> y-nə-ot, une hache -> y-nə-aʃ,
      # le haïssiez -> lə-a-i-sje) — sauf après une voyelle, où il se tait
      # comme devant une consonne (vie hors -> vi-ɔʁ)
      # (le u de -que/-gue ne se dit pas : barque hardie -> baʁ-kə-aʁ-di)
      return lettre_voyelle?(word.sub(/s\z/, '')[-2]) && !word.match?(/[qg]ues?\z/) if h_aspiré?(mot_suivant)

      # mode contemporain (mode: :contemporain), lecture de base : l'e CADUC
      # n'est pas compté devant une consonne (« mes pères criaient » -> pɛʁ,
      # 8 syllabes) ; ECaduc le rend ensuite selon la règle 1.2 b (pɛ-ʁə, 9) ;
      # en mode classique (mode: :classique, pause_e) il reste compté.
      # Exception : le schwa des monosyllabes grammaticaux (le, de, me,
      # te, se, que, ne, je, ce) est un « e fixe » — jamais élidé devant
      # une consonne (« le passé » -> lə-pa-se, 8 syllabes et non 7)
      !dierese && !pause_e && !compter_e_muet && !pronounced && !schwa_stable?(word)
    end

    # Le e final de +word+ est-il PRONONCÉ (EXCEPTIONS_E_PRONONCE, -Cre en
    # contexte classique, ciblage mot à mot, exceptions de re_e_garde_devant?) ?
    # Il reste alors compté même devant une pause : « ivre, complice » -> i-vʁə (2).
    # Deux drapeaux VOLONTAIREMENT différents : `on` (= Aligneur#re_actif?)
    # inclut compter_e_muet, `on_pause` non. Un -Cre devant une pause n'est
    # protégé qu'avec la diérèse (re-scan classique) : avec le seul
    # compter_e_muet (tirage contemporain), « ivre, » perd son e
    # (spec « ivre, » -> ivʁ).
    # +indice+ : position du mot (indices_e, indices_e_elagage) ; +t_lie+ :
    # le mot suivant est attaché par un trait d'union (t euphonique).
    def e_final_prononce?(word, mot_suivant, paused, opts, indice = nil, t_lie: true)
      return true if [opts[:indices_e], opts[:indices_e_elagage]].any? { |l| l&.include?(indice) }

      mots_re = opts[:mots_re]
      on = mots_re ? mots_re.include?(word) : (opts[:dierese] || opts[:compter_e_muet])
      on_pause = mots_re ? mots_re.include?(word) : opts[:dierese]
      opts[:mute_e_words]&.include?(word) || opts[:mots_e]&.include?(word) ||
        (t_lie && t_euphonique_geminee?(word, mot_suivant)) || cr_e_prononce?(word) || re_prononce?(word, on_pause) ||
        re_e_garde_devant?(word, mot_suivant, on, paused: paused, parle: opts[:parle])
    end

    # Phones à plat du vers + barrières de mots [début dans flat, mot
    # précédent, pause après le mot précédent] (voir marquer_syllabes).
    # Renvoie aussi les NOYAUX FORCÉS : indices des /y/ restaurés par une
    # diérèse (nuée -> ny-e), noyaux même devant une voyelle (voir
    # noyau_syllabique?).
    def aplatir_mots(words_out, words, paused)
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
    def compter_dierese(words_out)
      words_out.sum do |w|
        w[:pairs].count { |ph, restored| restored && %w[i u y].include?(ph) }
      end
    end

    # spans mot -> indices de syllabes (pour les outils en aval, ex.
    # scansion/accents) : même règle de noyau que compter_syllabes
    # (noyau_syllabique?), donc les spans ne peuvent pas dériver du compte
    def etendues_mots_pour(words, flat, barriers, noyaux = [])
      word_starts = barriers.map { |b| b[0] }
      syl = 0
      words.each_with_index.map do |w, k|
        start = barriers[k][0]
        fin = k + 1 < barriers.size ? barriers[k + 1][0] : flat.size
        first = syl
        syl += (start...fin).count { |fk| noyau_syllabique?(flat, fk, word_starts, noyaux) }
        { mot: w, debut: first, fin: syl - 1 }
      end
    end
  end

  # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
  private_class_method :cr_e_final_muet?, :phonemizer_ffi, :phonetiser_cli_protege, :espeak_ng, :phonetiser_cli,
                       :segments_repli, :aligner_mot, :metre_du_contexte, :valider_registre!,
                       :valider_mode!, :mots_candidats_plus_un, :aligner_ligne, :elider_avant_liaison,
                       :t_euphonique_geminee?, :glide_pronom_y, :liaison_inversion, :elaguer_schwas_restaures,
                       :elaguer_e_internes, :e_ement_muet?, :retirer_schwa_final?, :e_final_prononce?, :aplatir_mots,
                       :compter_dierese, :etendues_mots_pour
end
