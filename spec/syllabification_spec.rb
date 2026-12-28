# frozen_string_literal: true

# Tests RSpec pour lib/scansion/syllabification.rb (cœur du gem scansion).
#
# La couche espeak-ng (Scansion.espeak) est bouchonnée partout, donc les
# specs sont déterministes et tournent sans espeak-ng ni le gem phonemizer.
# Les bouchons enregistrent ce que le vrai espeak-ng produit pour chaque
# ligne (élisions comprises), ce qui est exactement ce que l'alignement
# doit gérer.
# Note : Resultat#phones porte les séparateurs de syllabes (« - »), pas les
# bouchons espeak bruts.

require_relative '../lib/scansion/syllabification'

BACKEND_LINES = [
  'Je chante, à voix basse, la belle table',
  "l'amour est mort entre tes bras",
  "aujourd'hui, l'héroïne & son ami — 31 ans !",
  'étrangères à ton nom, miroir'
].freeze

# [vers, sortie d'espeak-ng (bouchon), syllabes attendues] — mode contemporain
CAS_ALIGNES = [
  # consonne redoublée devant le même son : le 2e l/t est l'attaque du mot suivant
  ['telle la rose', 'tɛllaʁɔz', 'tɛl-la-ʁɔz'],
  # -te devant le t euphonique : e gardé (1.10)
  ['Aussi feuillette-t-il d’un doigt', 'osifœjɛttildœ̃dwa', 'o-si-fœ-jɛ-tə-til-dœ̃-dwa'],
  # lettres muettes : c après x, c devant q, s de lesquels ; « sch » -> ʃ
  ['un excès', 'œ̃nɛksɛ', 'œ̃-nɛk-sɛ'],
  ['acquis', 'aki', 'a-ki'],
  ['lesquels', 'lekɛl', 'le-kɛl'],
  ['Eschyle', 'ɛʃil', 'ɛ-ʃil'],
  # q final qu'espeak-ng ne dit pas (devant « mille » seulement) ; dit, il reste un k
  ['toi cinq mille', 'twasɛ̃mil', 'twa-sɛ̃-mil'],
  ['vingt-cinq mille livres', 'vɛ̃sɛ̃millivʁ', 'vɛ̃-sɛ̃-mil-livʁ'],
  ['cinq amis', 'sɛ̃kami', 'sɛ̃k-a-mi'],
  ['le coq chante', 'ləkɔkʃɑ̃t', 'lə-kɔk-ʃɑ̃t'],
  # s sonorisé au contact d'une consonne voisée
  ['disgrâce', 'dizgʁas', 'diz-gʁas'],
  # « ue » -> yɛ suivi d'une consonne : la suite reste au mot
  # cru-el : diérèse obligatoire après consonne + r (2.8 h)
  ['ton cruel amour', 'tɔ̃kʁyɛlamuʁ', 'tɔ̃-kʁy-ɛl-a-muʁ'],
  # e de -et : le ɛ est le sien, fondu ou non avec la voyelle suivante
  ['un stylet infondable', 'œ̃stilɛɛ̃fɔ̃dabl', 'œ̃-sti-lɛ-ɛ̃-fɔ̃-dabl'],
  ['se remet à couler', 'səʁəmɛtakule', 'sə-ʁə-mɛ-ta-ku-le'],
  # n fermant devant consonne ; voyelle après y/ï qui prend glide + voyelle
  ['ma croyance', 'makʁwajɑ̃s', 'ma-kʁwa-jɑ̃s'],
  ['chante alleluia', 'ʃɑ̃taleluja', 'ʃɑ̃t-a-le-lu-ja'],
  ['ce tripot païen', 'sətʁipopajɛ̃', 'sə-tʁi-po-pa-jɛ̃'],
  ['Caïus qu’on fit', 'kajyskɔ̃fi', 'ka-jys-kɔ̃-fi'],
  # c' commence par s : la fin muette ne lui vole pas son s (mais -st prononcé reste)
  ['Allons donc ! Citoyens, c’est au fait', 'alɔ̃dɔ̃ksitwajɛ̃sɛtofɛ', 'a-lɔ̃-dɔ̃k-si-twa-jɛ̃-sɛ-to-fɛ'],
  ['C’est Brest, c’est Toulon', 'sɛbʁɛstsɛtulɔ̃', 'sɛ-bʁɛst-sɛ-tu-lɔ̃'],
  # n/m devant le même son au mot suivant : pas pour -ment lu ɑ̃, ni -nu
  ['Pas un mouvement. Mon chauffeur', 'pazœ̃muvmɑ̃mɔ̃ʃofœʁ', 'pa-zœ̃-muv-mɑ̃-mɔ̃-ʃo-fœʁ'],
  ['devenu norme', 'dəvnynɔʁm', 'də-və-ny-nɔʁm'],
  # l final muet (outil, fusil)
  ['et outil au point', 'eutiopwɛ̃', 'e-u-ti-o-pwɛ̃']
].freeze

RSpec.describe Scansion do
  def stub_espeak(mapping)
    allow(described_class).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def process(line, **opts)
    described_class.traiter_ligne(line, **opts)
  end

  # lecture contemporaine de base, avant la règle 1.2 b (e caducs et
  # diérèse u choisis par Scansion::ECaduc) : ce que fait l'aligneur seul
  def plain(line) = described_class.scander_ligne(line)

  describe '.segments' do
    it "découpe l'IPA en segments voyelle/consonne" do
      expect(described_class.segments('ʃəval')).to eq(%w[ʃ ə v a l])
    end

    it 'attache les diacritiques nasaux à leur voyelle' do
      expect(described_class.segments('vɑ̃dʁ')).to eq(%w[v ɑ̃ d ʁ])
    end
  end

  describe '.marquer_syllabes' do
    it 'insère un - entre les syllabes (attaque maximale)' do
      expect(described_class.marquer_syllabes(%w[t a b l ə ʁ ɔ̃ d]))
        .to eq('ta-blə-ʁɔ̃d')
    end

    it 'garde la coda finale sans tiret' do
      expect(described_class.marquer_syllabes(%w[l a t a b l])).to eq('la-tabl')
    end

    it 'garde le glide dans le noyau (mi-ʁwaʁ)' do
      expect(described_class.marquer_syllabes(%w[m i ʁ w a ʁ])).to eq('mi-ʁwaʁ')
    end

    it 'sépare les hiatus (ə-e)' do
      expect(described_class.marquer_syllabes(%w[ə e ʁ o])).to eq('ə-e-ʁo')
    end
  end

  describe '.initiale_vocalique?' do
    it 'reconnaît les initiales vocaliques' do
      expect(described_class.initiale_vocalique?('orange')).to be true
      expect(described_class.initiale_vocalique?('homme')).to be true # h muet
    end

    it 'rejette les consonnes (h aspiré reste vocaliquement initial, voir elide_devant?)' do
      expect(described_class.initiale_vocalique?('rouge')).to be false
      expect(described_class.initiale_vocalique?('chien')).to be false
      expect(described_class.initiale_vocalique?('haie')).to be true  # h aspiré: /ɛz/ commence par une voyelle
      expect(described_class.elide_devant?('haie')).to be false # mais bloque l'élision
    end
  end

  describe "comptes de l'e muet" do
    it "mode classique (mode: :classique) : compte l'e muet final devant consonne" do
      stub_espeak('table ronde' => 'tablʁɔ̃d')
      r = process('table ronde', mode: :classique)
      expect(r).to have_attributes(aligne: true, phones: 'ta-blə-ʁɔ̃d',
                                   syllabes: 3)
    end

    it "mode contemporain (plain) : ne compte pas l'e muet devant une consonne" do
      stub_espeak('table ronde' => 'tablʁɔ̃d')
      r = plain('table ronde')
      expect(r).to have_attributes(aligne: true, phones: 'tabl-ʁɔ̃d',
                                   syllabes: 2)
    end

    it 'lecture de base : « mes pères criaient dessous mes pieds » -> 8 syllabes (pɛʁ)' do
      stub_espeak('mes pères criaient dessous mes pieds' => 'mepɛʁkʁiɛdəsumepje')
      r = plain('mes pères criaient dessous mes pieds')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('me-pɛʁ-kʁi-ɛ-də-su-me-pje')
    end

    it 'e fixe des monosyllabes grammaticaux : « le » n’est jamais élidé devant une consonne' do
      stub_espeak('derrière la tête le passé jouit' => 'dɛʁjɛʁlatɛtləpaseʒwi')
      r = plain('derrière la tête le passé jouit')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('dɛ-ʁjɛʁ-la-tɛt-lə-pa-se-ʒwi')
      expect(described_class.schwa_stable?('le')).to be true
      expect(described_class.schwa_stable?('de')).to be true
      expect(described_class.schwa_stable?('pères')).to be false
    end

    it "ne compte pas l'e muet en fin de vers" do
      stub_espeak('la table' => 'latabl')
      r = process('la table')
      expect(r).to have_attributes(phones: 'la-tabl', syllabes: 2)
    end

    it "élide l'e final devant un mot à initiale vocalique" do
      stub_espeak('table orange' => 'tablɔʁɑ̃ʒ')
      r = process('table orange')
      expect(r.phones).to eq('tabl-ɔ-ʁɑ̃ʒ')
    end

    it "mode classique (mode: :classique) : restaure l'e final devant un s muet" do
      stub_espeak('tables blanches' => 'tablblɑ̃ʃ')
      r = process('tables blanches', mode: :classique)
      expect(r.phones).to eq('ta-blə-blɑ̃ʃ')
    end

    it "ne compte pas l'e final devant une pause graphique (, ; : ! ? …)" do
      stub_espeak('la table, ronde' => 'latablʁɔ̃d') # espeak nettoie la virgule
      r = process('la table, ronde')
      expect(r).to have_attributes(aligne: true, phones: 'la-tabl-ʁɔ̃d',
                                   syllabes: 3)
    end

    it "mode classique (mode: :classique) : compte l'e final devant une consonne sans pause (contraste)" do
      stub_espeak('la table ronde' => 'latablʁɔ̃d') # idem, sans virgule
      r = process('la table ronde', mode: :classique)
      expect(r.phones).to eq('la-ta-blə-ʁɔ̃d')
    end

    it 'mode contemporain : pas de e devant une consonne sans pause non plus' do
      stub_espeak('la table ronde' => 'latablʁɔ̃d')
      r = plain('la table ronde')
      expect(r.phones).to eq('la-tabl-ʁɔ̃d')
    end
  end

  describe 'restauration interne et terminaisons' do
    it 'restaure les e muets internes' do
      stub_espeak('redemande encore' => 'ʁdmɑ̃dɑ̃kɔʁ')
      r = process('redemande encore')
      expect(r.phones).to eq('ʁə-də-mɑ̃d-ɑ̃-kɔʁ')
      expect(r.syllabes).to eq(5)
    end

    it "laisse les schwas qu'espeak prononce déjà" do
      stub_espeak('cheval' => 'ʃəval')
      r = process('cheval')
      expect(r.phones).to eq('ʃə-val')
      expect(r.syllabes).to eq(2)
    end

    it 'ne compte pas la terminaison -ent en fin de vers' do
      stub_espeak('ils chantent' => 'ilʃɑ̃t')
      r = process('ils chantent')
      expect(r.phones).to eq('il-ʃɑ̃t')
      expect(r.syllabes).to eq(2)
    end

    it 'prononce le -ent devant une consonne dans le vers (contexte classique)' do
      stub_espeak('ils chantent bien' => 'ilʃɑ̃tbjɛ̃')
      r = process('ils chantent bien', mode: :classique)
      expect(r).to have_attributes(aligne: true, phones: 'il-ʃɑ̃-tə-bjɛ̃',
                                   syllabes: 4)
    end

    it 'prononce le -ent devant un h aspiré (contexte classique)' do
      stub_espeak('ils chantent héros' => 'ilʃɑ̃teʁo')
      r = process('ils chantent héros', mode: :classique)
      expect(r).to have_attributes(aligne: true, phones: 'il-ʃɑ̃-tə-e-ʁo',
                                   syllabes: 5)
    end

    it 'ne prononce pas le -ent devant une voyelle, mais lie en t' do
      stub_espeak('ils chantent ici' => 'ilʃɑ̃ttisi')
      r = process('ils chantent ici')
      expect(r).to have_attributes(aligne: true, phones: 'il-ʃɑ̃t-ti-si',
                                   syllabes: 4)
    end

    it 'gère la liaison en t du -ent devant une voyelle' do
      stub_espeak('ils peuplent à peine' => 'ilpøpltapɛn')
      r = process('ils peuplent à peine')
      expect(r).to have_attributes(aligne: true, phones: 'il-pøpl-ta-pɛn',
                                   syllabes: 4)
    end

    it 'ne restaure pas le e nasal de -ent (violent -> vjolɑ̃)' do
      stub_espeak('un violent héros' => 'œ̃vjolɑ̃eʁo')
      r = process('un violent héros')
      expect(r).to have_attributes(aligne: true, phones: 'œ̃-vjo-lɑ̃-e-ʁo')
    end

    it 'ne prononce pas le -ent après une voyelle (-uent, -ient)' do
      stub_espeak('qui perpétuent le souvenir' => 'kipɛʁpetyləsuvniʁ')
      r = process('qui perpétuent le souvenir', mode: :classique)
      expect(r).to have_attributes(aligne: true,
                                   phones: 'ki-pɛʁ-pe-ty-lə-su-və-niʁ',
                                   syllabes: 8)
    end
  end

  describe 'cas phonologiques' do
    it 'respecte la liaison des pluriels' do
      stub_espeak('les amis' => 'lɛzami')
      r = process('les amis')
      expect(r.phones).to eq('lɛ-za-mi')
    end

    it 'traite un vers complet' do
      stub_espeak('Je chante, à voix basse, la belle table' =>
                  'ʒəʃɑ̃tavwabaslabɛltabl')
      r = process('Je chante, à voix basse, la belle table', mode: :classique)
      # classique : la pause ne fait pas taire le e (règle 1.5) — « basse, la »
      # garde le sien ; « chante, à » s'élide devant la voyelle
      expect(r).to have_attributes(aligne: true, syllabes: 10)
      expect(r.phones).to eq('ʒə-ʃɑ̃t-a-vwa-ba-sə-la-bɛ-lə-tabl')
    end
  end

  describe 'robustesse' do
    it "retombe sur la sortie espeak brute en cas d'échec d'alignement" do
      stub_espeak('chuchote' => 'fʁø') # incompatible avec l'orthographe
      r = process('chuchote')
      expect(r).to have_attributes(aligne: false, brut: 'fʁø', phones: 'fʁø')
    end

    it 'traite les lignes vides' do
      r = process('')
      expect(r).to have_attributes(aligne: true, phones: '', syllabes: 0)
    end
  end

  describe '.nettoyer_ipa' do
    it 'supprime marqueurs de langue, ponctuation et accents de stress' do
      expect(described_class.nettoyer_ipa('(en)kwhˈiə(fr), ')).to eq('kwhiə')
    end

    it "dé-anglicise les phones anglais d'espeak-ng et le U+0261" do
      expect(described_class.nettoyer_ipa('ɡʁɑ̃θð')).to eq('gʁɑ̃td')
    end

    it 'ramène əʊ, ʊ et ɜ à des voyelles françaises (Mohammed lu à l’anglaise)' do
      expect(described_class.nettoyer_ipa('(en)məʊhamɪd(fr)')).to eq('mohamid')
      expect(described_class.nettoyer_ipa('fʊtbɜːd')).to eq('futbœd')
    end

    it 'ramène ɐ à a : le a faible d’un mot lu à l’anglaise fait une syllabe' do
      expect(described_class.nettoyer_ipa('(en)pˌɪkɐdˈɪli(fr)')).to eq('pikadili')
      # Scansion.espeak rend la sortie d'espeak-ng nettoyée : celle du vers, telle qu'il la donne
      stub_espeak('Je redescends Piccadilly' => described_class.nettoyer_ipa('ʒə- ʁədɛsˈɑ̃ (en)pˌɪkɐdˈɪli(fr)'))
      r = plain('Je redescends Piccadilly')
      expect(r.aligne).to be true
      expect(r.phones).to eq('ʒə-ʁə-dɛ-sɑ̃-pi-ka-di-li')
    end
  end

  describe 'FINALES_MUETTES' do
    it 'reconnaît les terminaisons silencieuses' do
      expect('ent').to match(described_class::FINALES_MUETTES)
      expect('ufs').to match(described_class::FINALES_MUETTES)
      expect('aux').to match(described_class::FINALES_MUETTES)
      expect('xyz').not_to match(described_class::FINALES_MUETTES)
      expect('eta').not_to match(described_class::FINALES_MUETTES)
    end
  end

  describe '.mots_de / .marques_pause' do
    it 'extrait les mots en ignorant apostrophes et ponctuation' do
      expect(described_class.mots_de("L'été, c'est l'île !")).to eq(%w[l été c est l île])
    end

    it 'détecte les pauses graphiques après chaque mot' do
      expect(described_class.marques_pause('la table, ronde', %w[la table ronde]))
        .to eq([false, true, false])
    end
  end

  describe '.compter_syllabes' do
    it 'ne compte pas un y-glide devant une voyelle comme une syllabe' do
      expect(described_class.compter_syllabes(%w[f y i j ɛ])).to eq(2)
    end

    it 'compte chaque voyelle sinon' do
      expect(described_class.compter_syllabes(%w[ʒ ə ʃ ɑ̃ t ə])).to eq(3)
    end
  end

  describe 'exceptions -Cr- (astre, entendre, entre, ventre)' do
    it 'compte le e final de « entendre » devant une consonne (alexandrine à 12)' do
      stub_espeak("Pour t'entendre sonner, je monte sur ma tour," =>
                  'puʁtɑ̃tɑ̃dʁsɔneʒəmɔ̃tsyʁmatuʁ')
      r = process("Pour t'entendre sonner, je monte sur ma tour,", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('puʁ-tɑ̃-tɑ̃-dʁə-sɔ-ne-ʒə-mɔ̃-tə-syʁ-ma-tuʁ')
    end

    it 'ne compte pas le e de « entendre » en fin de vers' do
      stub_espeak('entendre' => 'ɑ̃tɑ̃dʁ')
      r = process('entendre')
      expect(r).to have_attributes(aligne: true, phones: 'ɑ̃-tɑ̃dʁ', syllabes: 2)
    end

    it 'élide le e de « entendre » devant une voyelle' do
      stub_espeak('entendre ami' => 'ɑ̃tɑ̃dʁami')
      r = process('entendre ami')
      expect(r).to have_attributes(aligne: true, phones: 'ɑ̃-tɑ̃dʁ-a-mi', syllabes: 4)
    end

    it 'compte le e final de « astre » devant une consonne (as-tʁə, 2 syllabes)' do
      stub_espeak("L'astre n'est encor qu'étincelle ;" => 'lastʁnɛtɑ̃kɔʁketɛ̃sɛl')
      r = process("L'astre n'est encor qu'étincelle ;")
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('la-stʁə-nɛ-tɑ̃-kɔʁ-ke-tɛ̃-sɛl')
    end

    it 'ne compte pas le e de « astre » en fin de vers' do
      stub_espeak("l'astre" => 'lastʁ')
      r = process("l'astre")
      expect(r).to have_attributes(aligne: true, phones: 'lastʁ', syllabes: 1)
    end

    it 'élide le e de « astre » devant une voyelle (comme un mot normal)' do
      stub_espeak("l'astre ami" => 'lastʁami')
      r = process("l'astre ami")
      expect(r).to have_attributes(aligne: true, phones: 'lastʁ-a-mi', syllabes: 3)
    end

    it 'compte le e final de « entre » devant une consonne (ɑ̃-tʁə)' do
      stub_espeak("l'amour est mort entre tes bras" => 'lamuʁɛmɔʁɑ̃tʁtebʁa')
      r = process("l'amour est mort entre tes bras")
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('la-muʁ-ɛ-mɔʁ-ɑ̃-tʁə-te-bʁa')
    end

    it 'elide le e de « entre » devant une voyelle (comme un mot normal)' do
      stub_espeak('entre amis' => 'ɑ̃tʁami')
      r = process('entre amis')
      expect(r.phones).to eq('ɑ̃tʁ-a-mi')
      expect(r.syllabes).to eq(3)
    end

    it 'ne compte pas le e de « entre » en fin de vers' do
      stub_espeak('dans mon ventre' => 'dɑ̃mɔ̃vɑ̃tʁ')
      r = process('dans mon ventre')
      expect(r.phones).to eq('dɑ̃-mɔ̃-vɑ̃tʁ')
      expect(r.syllabes).to eq(3)
    end

    it 'garde le e muet des autres mots en -Cr- (arbre -> aʁbʁ)' do
      stub_espeak('un grand arbre' => 'œ̃ɡʁɑ̃taʁbʁ')
      r = process('un grand arbre')
      expect(r.phones).to eq('œ̃ɡ-ʁɑ̃-taʁbʁ')
      expect(r.syllabes).to eq(3)
    end

    it 'compte le e final de « être » (peut-être) devant une consonne (pø-ɛ-tʁə)' do
      stub_espeak('Ô lâche ! Et peut-être demain,' => 'olaʃepøɛtʁdəmɛ̃')
      r = process('Ô lâche ! Et peut-être demain,')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('o-laʃ-e-pø-ɛ-tʁə-də-mɛ̃')
    end

    it 'ne compte pas le e de « être » en fin de vers (peut-être -> pø-ɛtʁ)' do
      stub_espeak('peut-être' => 'pøɛtʁ')
      r = process('peut-être')
      expect(r).to have_attributes(aligne: true, phones: 'pø-ɛtʁ', syllabes: 2)
    end
  end

  describe 'alignement : m fusionné entre deux mots (nom, miroir)' do
    it "aligne « étrangères à ton nom, miroir » (espeak ne rend qu'un m)" do
      stub_espeak('étrangères à ton nom, miroir' => 'etʁɑ̃ʒɛʁzatɔ̃nɔ̃miʁwaʁ')
      r = plain('étrangères à ton nom, miroir')
      # lecture de base contemporaine (scander_ligne), le -es de « étrangères » ne
      # garde pas son e de liaison devant « à » (règle 1.3, pluriels) ;
      # le s fait liaison en z ; le m de « nom, miroir » est rendu à « miroir »
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('e-tʁɑ̃-ʒɛʁ-za-tɔ̃-nɔ̃-mi-ʁwaʁ')
      # en classique, le e est compté (9)
      r2 = process('étrangères à ton nom, miroir', mode: :classique)
      expect(r2).to have_attributes(aligne: true, syllabes: 9)
    end
  end

  describe 'alignement : j ou g doux rendu par l’affriquée dʒ (emprunts)' do
    it 'aligne « un job » : le j prend d et ʒ' do
      stub_espeak('un job' => 'œ̃dʒɔb')
      r = plain('un job')
      expect(r).to have_attributes(aligne: true, phones: 'œ̃-dʒɔb')
      expect(r.etendues_mots.map { |e| [e[:debut], e[:fin]] }).to eq([[0, 0], [1, 1]])
    end

    it 'aligne « un gin » (g doux)' do
      stub_espeak('un gin' => 'œ̃dʒin')
      expect(plain('un gin')).to have_attributes(aligne: true, phones: 'œ̃-dʒin')
    end

    it 'laisse « dj » à ses deux lettres (le djihad)' do
      stub_espeak('le djihad' => 'lədʒjad')
      expect(plain('le djihad')).to have_attributes(aligne: true, phones: 'lə-dʒjad')
    end
  end

  describe 'h aspiré : hisser' do
    it 'ne élide pas le e de « se » devant « hisser » (h aspiré, 3 syllabes)' do
      stub_espeak('mais se hisser plutôt vers le connu,' =>
                  'mɛsəiseplytovɛʁləkɔny')
      r = process('mais se hisser plutôt vers le connu,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 10)
      expect(r.phones).to eq('mɛ-sə-i-se-ply-to-vɛʁ-lə-kɔ-ny')
    end

    it "h aspiré (hisser, hasard) bloque l'élision ; h muet (homme) élide" do
      expect(described_class.h_aspiré?('hisser')).to be true
      expect(described_class.h_aspiré?('hasard')).to be true
      expect(described_class.h_aspiré?('homme')).to be false
      # phonétiquement, tout h est muet : le mot commence par une voyelle
      expect(described_class.initiale_vocalique?('hasard')).to be true
      expect(described_class.elide_devant?('hasard')).to be false # « le hasard » ne élide PAS
      expect(described_class.elide_devant?('homme')).to be true
      stub_espeak('le hasard' => 'ləazaʁ', "l'homme" => 'lɔm', 'le hisser' => 'ləise',
                  'au hasard' => 'oazaʁ')
      # h muet: elision (« l'homme » -> lɔm) ; h aspiré: e compté, voyelle pleine
      expect(process("l'homme")).to have_attributes(aligne: true, phones: 'lɔm', syllabes: 1)
      expect(process('le hasard', mode: :classique)).to have_attributes(aligne: true, phones: 'lə-a-zaʁ', syllabes: 3)
      expect(process('le hisser', mode: :classique)).to have_attributes(aligne: true, phones: 'lə-i-se', syllabes: 3)
      expect(process('au hasard')).to have_attributes(aligne: true, phones: 'o-a-zaʁ', syllabes: 3)
    end

    it 'reconnaît le h aspiré par radical (haute, honteux, haïssiez) sans prendre les h muets voisins' do
      %w[haute hauteur honteux hurlant haïssiez hâte huit héros].each do |w|
        expect(described_class.h_aspiré?(w)).to be(true), w
      end
      %w[humain humble huître héroïne héroïque horizon homme].each do |w|
        expect(described_class.h_aspiré?(w)).to be(false), w
      end
    end

    it 'dit le e final devant un h aspiré dans les deux régimes, sauf après une voyelle' do
      stub_espeak('une haute idée de l’humain,' => 'ynotidedəlymɛ̃', 'sa vie hors du temps' => 'saviɔʁdytɑ̃')
      %i[contemporain classique].each do |mode|
        expect(process('une haute idée de l’humain,', mode: mode).phones).to eq('y-nə-ot-i-de-də-ly-mɛ̃')
        expect(process('sa vie hors du temps', mode: mode).phones).to eq('sa-vi-ɔʁ-dy-tɑ̃')
      end
    end

    it 'dit aussi le e d’un mot en -Cre devant un h aspiré, en contemporain (sombre héros)' do
      stub_espeak('un sombre héros sortit' => 'œ̃sɔ̃bʁeʁosɔʁti')
      expect(process('un sombre héros sortit', mode: :contemporain).phones).to eq('œ̃-sɔ̃-bʁə-e-ʁo-sɔʁ-ti')
    end
  end

  describe 'diérèse' do
    it '« y » + voyelle après consonne ou h se scinde comme « i » (hyacinthe, hyène)' do
      stub_espeak("D'hyacinthe et d'or ;" => 'djasɛ̃tedɔʁ', 'La hyène rôde' => 'lajɛnʁod')
      expect(described_class.scander_ligne("D'hyacinthe et d'or ;", mots_dierese: ['hyacinthe']).phones)
        .to eq('di-ja-sɛ̃t-e-dɔʁ')
      expect(described_class.scander_ligne('La hyène rôde', mots_dierese: ['hyène']).phones).to eq('la-i-jɛn-ʁod')
      expect('hyacinthe').to match(Scansion::MOT_DIERESE)
      expect('voyage').not_to match(Scansion::MOT_DIERESE)
      expect('yeux').not_to match(Scansion::MOT_DIERESE)
    end

    it 'coupe un i-glide en deux syllabes avec mode: :classique (violent -> vi-jɔ...)' do
      stub_espeak('un violent héros' => 'œ̃vjolɑ̃eʁo')
      r = described_class.traiter_ligne('un violent héros', mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 1, syllabes: 6)
      expect(r.phones).to eq('œ̃-vi-jo-lɑ̃-e-ʁo')
    end

    it "ne s'applique pas avec mode: :contemporain" do
      stub_espeak('un violent héros' => 'œ̃vjolɑ̃eʁo')
      r = process('un violent héros')
      expect(r.dierese).to eq(0)
      expect(r.phones).to eq('œ̃-vjo-lɑ̃-e-ʁo')
    end

    it 'coupe un u-glide en deux syllabes avec mode: :classique (nuées -> nu-ées)' do
      stub_espeak("Vous surgissez ! voici qu'à travers les nuées" =>
                  'vusyʁʒisevwasikatʁavɛʁlenye')
      r = described_class.traiter_ligne("Vous surgissez ! voici qu'à travers les nuées",
                                        mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 1, syllabes: 12)
      expect(r.phones).to eq('vu-syʁ-ʒi-se-vwa-si-ka-tʁa-vɛʁ-le-ny-e')
    end

    it 'coupe le u de « exténuées » (ex-té-nu-ée, alexandrine à 12)' do
      stub_espeak("Liberté, qu'invoquaient nos voix exténuées," =>
                  'libɛʁtekɛ̃vokɛnovwaɛkstenye')
      r = described_class.traiter_ligne("Liberté, qu'invoquaient nos voix exténuées,",
                                        mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 1, syllabes: 12)
      expect(r.phones).to eq('li-bɛʁ-te-kɛ̃-vo-kɛ-no-vwa-ɛk-ste-ny-e')
    end

    it 'garde « nuées » à 1 syllabe sans diérèse (contemporain)' do
      stub_espeak("Vous surgissez ! voici qu'à travers les nuées" =>
                  'vusyʁʒisevwasikatʁavɛʁlenye')
      r = process("Vous surgissez ! voici qu'à travers les nuées")
      expect(r).to have_attributes(dierese: 0, syllabes: 11)
      expect(r.phones).to eq('vu-syʁ-ʒi-se-vwa-si-ka-tʁa-vɛʁ-le-nye')
    end

    it 'ne scinde pas le « ue » inaccentué même avec mode: :classique (ruelle -> ʁyɛl)' do
      stub_espeak('une ruelle' => 'ynʁyɛl')
      r = described_class.traiter_ligne('une ruelle', mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 0, syllabes: 3)
      expect(r.phones).to eq('y-nə-ʁyɛl')
    end

    it 'coupe le « ua » final en deux syllabes avec mode: :classique (ruas -> ru-as)' do
      stub_espeak('Toi qui, le front levé, te ruas dans le crime,' =>
                  'twakiləfʁɔ̃ləvetəʁyadɑ̃ləkʁim')
      r = described_class.traiter_ligne('Toi qui, le front levé, te ruas dans le crime,',
                                        mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 1, syllabes: 12)
      expect(r.phones).to eq('twa-ki-lə-fʁɔ̃-lə-ve-tə-ʁy-a-dɑ̃-lə-kʁim')
    end

    it 'garde « ruas » à 1 syllabe sans diérèse (contemporain)' do
      stub_espeak('Toi qui, le front levé, te ruas dans le crime,' =>
                  'twakiləfʁɔ̃ləvetəʁyadɑ̃ləkʁim')
      r = process('Toi qui, le front levé, te ruas dans le crime,')
      # « le »/« te » ont un e fixe : jamais élidés devant une consonne (11)
      expect(r).to have_attributes(dierese: 0, syllabes: 11)
      expect(r.phones).to eq('twa-ki-lə-fʁɔ̃-lə-ve-tə-ʁya-dɑ̃-lə-kʁim')
    end

    it 'ne scinde pas le « ua » interne (nuage -> nyaʒ, 1 syllabe) même avec mode: :classique' do
      stub_espeak('un nuage' => 'œ̃nyaʒ')
      r = described_class.traiter_ligne('un nuage', mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 0, syllabes: 2)
      expect(r.phones).to eq('œ̃-nyaʒ')
    end

    it 'coupe le « ou » devant « a » avec mode: :classique (couardise -> cou-ar-dise)' do
      stub_espeak('Malgré ta couardise, il faut combattre, allons !' =>
                  'malgʁetakwaʁdizilfokɔ̃batʁalɔ̃')
      r = described_class.traiter_ligne('Malgré ta couardise, il faut combattre, allons !',
                                        mode: :classique)
      expect(r).to have_attributes(aligne: true, dierese: 1, syllabes: 12)
      expect(r.phones).to eq('mal-gʁe-ta-ku-aʁ-diz-il-fo-kɔ̃-batʁ-a-lɔ̃')
    end

    it 'garde « couardise » à 2 syllabes sans diérèse (contemporain)' do
      stub_espeak('Malgré ta couardise, il faut combattre, allons !' =>
                  'malgʁetakwaʁdizilfokɔ̃batʁalɔ̃')
      r = process('Malgré ta couardise, il faut combattre, allons !')
      expect(r).to have_attributes(dierese: 0, syllabes: 11)
      expect(r.phones).to eq('mal-gʁe-ta-kwaʁ-diz-il-fo-kɔ̃-batʁ-a-lɔ̃')
    end
  end

  describe 'EXCEPTIONS_E_PRONONCE étendu (guerre, maître, œuvre, battre, entendre, ' \
           'croître, hydre, tonnerre + pluriels)' do
    it 'astre compte 2 syllabes (as-tre) : 8 syllabes au lieu de 7' do
      stub_espeak("L'astre n'est encor qu'étincelle ;" => 'lastʁnɛtɑ̃kɔʁketɛ̃sɛl')
      r = process("L'astre n'est encor qu'étincelle ;")
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('la-stʁə-nɛ-tɑ̃-kɔʁ-ke-tɛ̃-sɛl')
    end
    it 'pluriel en -s : astres -> za-stʁə (8 syllabes)' do
      stub_espeak('Mener tous les astres la nuit ;' => 'mənetulezastʁlanyi')
      r = process('Mener tous les astres la nuit ;')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('mə-ne-tu-le-za-stʁə-la-nyi')
    end
    it 'pluriel en -s : hydres -> zi-dʁə (12 syllabes)' do
      stub_espeak('Ne voit-il pas ramper les hydres sur leurs ventres ?' => 'nəvwailpaʁɑ̃pelezidʁsyʁlœʁvɑ̃tʁ')
      r = process('Ne voit-il pas ramper les hydres sur leurs ventres ?', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('nə-vwa-til-pa-ʁɑ̃-pe-le-zi-dʁə-syʁ-lœʁ-vɑ̃tʁ')
    end
    it 'pluriel en -s : tonnerres -> tɔ-nɛ-ʁə (8 syllabes)' do
      stub_espeak('Et les tonnerres dans la nue,' => 'eletɔnɛʁdɑ̃lany')
      r = process('Et les tonnerres dans la nue,')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('e-le-tɔ-nɛ-ʁə-dɑ̃-la-ny')
    end
    it 'guerre -> gɛ-ʁə (12 syllabes)' do
      stub_espeak("La guerre s'est dressée, et j'ai vu, moi rêveur," => 'lagɛʁsɛdʁɛseeʒevymwaʁɛvœʁ')
      r = process("La guerre s'est dressée, et j'ai vu, moi rêveur,")
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('la-gɛ-ʁə-sɛ-dʁɛ-se-e-ʒe-vy-mwa-ʁɛ-vœʁ')
    end
    it 'maître -> mɛ-tʁə (12 syllabes)' do
      stub_espeak('Comme un maître qui rentre en sa maison déserte,' => 'kɔmœ̃mɛtʁkiʁɑ̃tʁɑ̃samɛzɔ̃dezɛʁt')
      r = process('Comme un maître qui rentre en sa maison déserte,')
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('kɔm-œ̃-mɛ-tʁə-ki-ʁɑ̃tʁ-ɑ̃-sa-mɛ-zɔ̃-de-zɛʁt')
    end
    it 'œuvre -> nœ-vʁə (12 syllabes)' do
      stub_espeak("Parce qu'il ne fait pas son œuvre tout de suite," => 'paʁskilnəfɛpasɔ̃nœvʁtudəsyit')
      r = process("Parce qu'il ne fait pas son œuvre tout de suite,", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('paʁ-sə-kil-nə-fɛ-pa-sɔ̃-nœ-vʁə-tu-də-syit')
    end
    it 'entendre -> tɑ̃-dʁə (12 syllabes)' do
      stub_espeak("Pour t'entendre sonner, je monte sur ma tour," => 'puʁtɑ̃tɑ̃dʁsɔneʒəmɔ̃tsyʁmatuʁ')
      r = process("Pour t'entendre sonner, je monte sur ma tour,", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('puʁ-tɑ̃-tɑ̃-dʁə-sɔ-ne-ʒə-mɔ̃-tə-syʁ-ma-tuʁ')
    end
    it 'combattre -> kɔ̃-batʁ (12 syllabes avec la diérèse de couardise)' do
      stub_espeak('Malgré ta couardise, il faut combattre, allons !' => 'malgʁetakwaʁdizilfokɔ̃batʁalɔ̃')
      r = described_class.traiter_ligne('Malgré ta couardise, il faut combattre, allons !', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('mal-gʁe-ta-ku-aʁ-diz-il-fo-kɔ̃-batʁ-a-lɔ̃')
    end
    it 'diérèse u+eu : majestueux -> ma-jes-tu-eux (6 syllabes)' do
      stub_espeak('Majestueux amour !' => 'maʒɛstyøzamuʁ')
      r = described_class.traiter_ligne('Majestueux amour !', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('ma-ʒɛs-ty-ø-za-muʁ')
    end
    it 'sans diérèse : ma-ʒɛs-tyø (5 syllabes)' do
      stub_espeak('Majestueux amour !' => 'maʒɛstyøzamuʁ')
      r = process('Majestueux amour !')
      expect(r).to have_attributes(aligne: true, syllabes: 5)
      expect(r.phones).to eq('ma-ʒɛst-yø-za-muʁ')
    end
    it "le n de « quand » est l'initiale de « nous » (kɑ̃-nu) et « ombre » garde son e (l'om-bʁə) : 12 syllabes" do
      stub_espeak("Quand nous marchons, courbés, dans l'ombre du martyre," => 'kɑ̃numaʁʃɔ̃kuʁbedɑ̃lɔ̃bʁdymaʁtiʁ')
      r = process("Quand nous marchons, courbés, dans l'ombre du martyre,")
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('kɑ̃-nu-maʁ-ʃɔ̃-kuʁ-be-dɑ̃-lɔ̃-bʁə-dy-maʁ-tiʁ')
    end
    it 'idem : aligné à 12 syllabes' do
      stub_espeak('Mais, quand nous étendons les bras dans cette brume,' => 'mɛkɑ̃nuzetɑ̃dɔ̃lebʁadɑ̃sɛtbʁym')
      r = process('Mais, quand nous étendons les bras dans cette brume,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('mɛ-kɑ̃-nu-ze-tɑ̃-dɔ̃-le-bʁa-dɑ̃-sɛ-tə-bʁym')
    end
    it "« nous nous » : le n initial de « nous » n'est PAS légué (régression)" do
      stub_espeak("Nous entendons quelqu'un derrière nous nous dire :" => 'nuzɑ̃tɑ̃dɔ̃kɛlkœ̃dɛʁjɛʁnunudiʁ')
      r = process("Nous entendons quelqu'un derrière nous nous dire :", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('nu-zɑ̃-tɑ̃-dɔ̃-kɛlk-œ̃-dɛ-ʁjɛ-ʁə-nu-nu-diʁ')
    end
    it 'suite nasale « ɑ̃i » scindée à la frontière : comment-il = 3 syllabes (8 au total)' do
      stub_espeak("Comment il fait tout ce qu'il fait." => 'kɔmɑ̃ilfɛtusəkilfɛ')
      r = process("Comment il fait tout ce qu'il fait.", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('kɔ-mɑ̃-il-fɛ-tu-sə-kil-fɛ')
    end
    it 'idem (8 syllabes)' do
      stub_espeak("Je sais comment il a fait l'homme," => 'ʒəsɛkɔmɑ̃ilafɛlɔm')
      r = process("Je sais comment il a fait l'homme,", mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('ʒə-sɛ-kɔ-mɑ̃-il-a-fɛ-lɔm')
    end
    it 'hiatus étendue-où : le y de « dyu » est un noyau /y/ compté (8 syllabes)' do
      stub_espeak("Et l'étendue où l'esprit passe ?" => 'eletɑ̃dyulɛspʁipas')
      r = process("Et l'étendue où l'esprit passe ?")
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('e-le-tɑ̃-dy-u-lɛ-spʁi-pas')
    end
    it 'hiatus inter-mot : « tu es » -> ty-ɛ, pas de synérèse entre deux mots (on écrirait « t’es »)' do
      stub_espeak('tu es là' => 'tyɛla')
      r = process('tu es là', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 3)
      expect(r.phones).to eq('ty-ɛ-la')
    end
    it 'hiatus inter-mot : « nu et » -> ny-e, mais le glide reste à l’intérieur du mot (fuyait, nuit)' do
      stub_espeak('nu et seul' => 'nyesœl', 'la nuit fuyait' => 'lanyifyijɛ')
      expect(process('nu et seul', mode: :contemporain).phones).to eq('ny-e-sœl')
      expect(process('la nuit fuyait', mode: :contemporain).phones).to eq('la-nyi-fyi-jɛ')
    end
    it 'le « j » de appuyer (a-p-yi-j-e) est consommé et « ombre » garde son e : 8 syllabes' do
      stub_espeak("Appuyer dans l'ombre du vide" => 'apyijedɑ̃lɔ̃bʁdyvid')
      r = process("Appuyer dans l'ombre du vide")
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('ap-yi-je-dɑ̃-lɔ̃-bʁə-dy-vid')
    end
    it '« ombre » garde son e prononcé devant une consonne (ombres du soir -> zɔ̃-bʁə)' do
      stub_espeak('les ombres du soir' => 'lezɔ̃bʁdyswaʁ')
      r = process('les ombres du soir')
      expect(r).to have_attributes(aligne: true, syllabes: 5)
      expect(r.phones).to eq('le-zɔ̃-bʁə-dy-swaʁ')
    end
    it "« l'ombre » s'élide devant une voyelle (ombre = 1 syllabe)" do
      stub_espeak("Dans l'ombre où sont les morts !" => 'dɑ̃lɔ̃bʁusɔ̃lemɔʁ')
      r = process("Dans l'ombre où sont les morts !")
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('dɑ̃-lɔ̃bʁ-u-sɔ̃-le-mɔʁ')
    end
    it '« ombres » en fin de vers : e non compté (pluriel EXCEPTIONS_E_PRONONCE)' do
      stub_espeak("suivie d'ombres" => 'syividɔ̃bʁ')
      r = process("suivie d'ombres")
      expect(r).to have_attributes(aligne: true, syllabes: 3)
      expect(r.phones).to eq('syi-vi-dɔ̃bʁ')
    end
  end

  describe 'hiatus entre deux mots (compter_syllabes avec barrières)' do
    it "ne traite pas le y d'un hiatus inter-mot comme un glide (dy-u = 2)" do
      expect(described_class.compter_syllabes(%w[d y u], [[2, 'étendue', false]])).to eq(2)
    end

    it "garde la règle du glide à l'intérieur d'un mot (f-yi-jɛ = 2)" do
      expect(described_class.compter_syllabes(%w[f y i j ɛ])).to eq(2)
      expect(described_class.compter_syllabes(%w[d y u])).to eq(1)
    end
  end

  describe 'e final des mots en -Cre en contexte classique (re_prononce?)' do
    it 'contexte classique : « sombre » compte son e final (sɔ̃-bʁə, 8 syllabes)' do
      stub_espeak('O sombre mer, que me veux-tu ?' => 'osɔ̃bʁmɛʁkəməvøty')
      r = described_class.traiter_ligne('O sombre mer, que me veux-tu ?', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('o-sɔ̃-bʁə-mɛʁ-kə-mə-vø-ty')
    end
    it 'mode contemporain : « sombre » devant « mer » (labiale m) garde son e (sɔ̃-bʁə, 8 ; except. 1.7)' do
      stub_espeak('O sombre mer, que me veux-tu ?' => 'osɔ̃bʁmɛʁkəməvøty')
      r = process('O sombre mer, que me veux-tu ?')
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('o-sɔ̃-bʁə-mɛʁ-kə-mə-vø-ty')
    end
    it 'mode contemporain, exception 1.7 : « votre part » -> vo-tʁə-paʁ (6 syllabes)' do
      stub_espeak('ait lieu de votre part' => 'ɛljødəvotʁpaʁ')
      r = process('ait lieu de votre part')
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('ɛ-ljø-də-vo-tʁə-paʁ')
    end
    it 'mode contemporain, exception 1.7 : « votre rang » -> vo-tʁə-ʁɑ̃ (double r évité)' do
      stub_espeak('votre rang' => 'votʁʁɑ̃')
      r = process('votre rang')
      expect(r).to have_attributes(aligne: true, syllabes: 3)
      expect(r.phones).to eq('vo-tʁə-ʁɑ̃')
    end
    it 'mode contemporain, exception 1.7 : -que/-gue gardent leur e devant une labiale, pas -ce' do
      stub_espeak('vague pâle' => 'vagpal', 'banque pâle' => 'bɑ̃kpal', 'vague nuit' => 'vagnyi',
                  'douce pont' => 'duspɔ̃')
      expect(plain('vague pâle').phones).to eq('va-gə-pal')
      expect(plain('banque pâle').phones).to eq('bɑ̃-kə-pal')
      expect(plain('vague nuit').phones).to eq('vag-nyi')
      expect(plain('douce pont').phones).to eq('dus-pɔ̃')
    end
    it '« comment » : le 2e m ne ferme pas de nasale, pas de ə après -ment (kɔ-mɑ̃)' do
      stub_espeak('voilà comment les braves' => 'vwalakɔmɑ̃lebʁav')
      expect(process('voilà comment les braves', mode: :classique).phones).to eq('vwa-la-kɔ-mɑ̃-le-bʁav')
    end
    it 'mode contemporain : un -Cre pluriel devant voyelle perd son e (ombres comme les autres)' do
      stub_espeak('des ombres immortelles' => 'dezɔ̃bʁzimɔʁtɛl')
      expect(plain('des ombres immortelles').phones).to eq('de-zɔ̃bʁ-zim-mɔʁ-tɛl')
      expect(process('des ombres immortelles', mode: :classique).phones).to eq('de-zɔ̃-bʁə-zim-mɔʁ-tɛl')
    end
    # -ure devant « r » : le e tombe (« écriture ramène » -> kʁi-tyʁ-ʁa-mɛn) ;
    # l’exception r de la règle 1.7 ne vaut que pour les -rre et les vrais -Cre
    it 'mode contemporain : -ure devant « r » élide son e' do
      stub_espeak('L’écriture ramène tout au moment présent' => 'lekʁityʁʁamɛntutomomɑ̃pʁezɑ̃')
      r = plain('L’écriture ramène tout au moment présent')
      expect(r.phones).to include('kʁi-tyʁ-ʁa-mɛn')
    end
    it 'mode contemporain : « votre ami » s\'élide normalement (votʁ-a-mi, 3 syllabes)' do
      stub_espeak('votre ami' => 'votʁami')
      r = process('votre ami')
      expect(r).to have_attributes(aligne: true, syllabes: 3)
      expect(r.phones).to eq('votʁ-a-mi')
    end
    it 'contexte classique : « notre » -> no-tʁə (6 syllabes)' do
      stub_espeak('Qui vole à Notre-Dame.' => 'kivɔlanotʁdam')
      r = described_class.traiter_ligne('Qui vole à Notre-Dame.', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('ki-vɔl-a-no-tʁə-dam')
    end
    it 'mode contemporain : « notre » devant consonne garde son e, trois consonnes sinon (6 syllabes)' do
      stub_espeak('Qui vole à Notre-Dame.' => 'kivɔlanotʁdam')
      r = process('Qui vole à Notre-Dame.', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('ki-vɔl-a-no-tʁə-dam')
    end

    it 'mode contemporain : -Cre devant consonne garde son e, mais pas devant voyelle ni pause' do
      stub_espeak('une sombre nuit' => 'ynsɔ̃bʁnɥi', 'sombre, la nuit' => 'sɔ̃bʁlanɥi',
                  'sombre ami' => 'sɔ̃bʁami', 'les autres professeurs' => 'lezotʁpʁofɛsœʁ',
                  'noires, mornes' => 'nwaʁmɔʁn', 'Si bien que, par moments' => 'sibjɛ̃kəpaʁmomɑ̃')
      {
        'une sombre nuit' => 'yn-sɔ̃-bʁə-nɥi', 'sombre, la nuit' => 'sɔ̃bʁ-la-nɥi', 'sombre ami' => 'sɔ̃bʁ-a-mi',
        'les autres professeurs' => 'le-zo-tʁə-pʁo-fɛ-sœʁ', # pluriel : même règle
        'noires, mornes' => 'nwaʁ-mɔʁn', # -re après voyelle, devant pause : tombe
        'Si bien que, par moments' => 'si-bjɛ̃-kə-paʁ-mo-mɑ̃' # monosyllabe à e stable : gardé à la pause
      }.each { |vers, attendu| expect(plain(vers).phones).to eq(attendu), vers }
    end
    it '« ivre, » devant une pause garde son e compté en classique (i-vʁə, 12 syllabes)' do
      stub_espeak('Le soldat, gai, féroce, ivre, complice obscur,' => 'ləsɔldagefeʁɔsivʁkɔ̃plisɔbskyʁ')
      r = described_class.traiter_ligne('Le soldat, gai, féroce, ivre, complice obscur,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('lə-sɔl-da-ge-fe-ʁɔs-i-vʁə-kɔ̃-plis-ɔb-skyʁ')
    end
    it 'mode contemporain : « ivre, » -> ivʁ devant la virgule, « le » garde son e fixe (11 syllabes)' do
      stub_espeak('Le soldat, gai, féroce, ivre, complice obscur,' => 'ləsɔldagefeʁɔsivʁkɔ̃plisɔbskyʁ')
      r = process('Le soldat, gai, féroce, ivre, complice obscur,', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 11)
      expect(r.phones).to eq('lə-sɔl-da-ge-fe-ʁɔs-ivʁ-kɔ̃-plis-ɔb-skyʁ')
    end
    it "-Cre devant une pause : « l'astre, brillant » garde son e en classique, le perd en contemporain" do
      stub_espeak("l'astre, brillant" => 'lastʁbʁijɑ̃')
      expect(process("l'astre, brillant", mode: :classique).phones).to eq('la-stʁə-bʁi-jɑ̃')
      expect(process("l'astre, brillant", mode: :contemporain).phones).to eq('lastʁ-bʁi-jɑ̃')
    end
    it "pluriel en -s d'un mot en -vre : « pauvres » -> po-vʁə (6 syllabes)" do
      stub_espeak('Pauvres petits oiseaux !' => 'povʁpətizwazo')
      r = described_class.traiter_ligne('Pauvres petits oiseaux !', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 6)
      expect(r.phones).to eq('po-vʁə-pə-ti-zwa-zo')
    end
  end

  describe 'ciblage mot à mot indépendant (mots_e, mots_dierese)' do
    let(:vers) { 'les alouettes lestes qui mélangent' }

    before { stub_espeak(vers => 'lezalwɛtlɛstkimelɑ̃ʒ') }

    it 'mots_e : e final compté sur ces seuls mots, -es pluriel compris' do
      expect(described_class.scander_ligne(vers, mots_e: ['lestes']).phones).to eq('le-za-lwɛt-lɛs-tə-ki-me-lɑ̃ʒ')
      expect(described_class.scander_ligne(vers, mots_e: ['alouettes']).phones).to eq('le-za-lwɛ-tə-lɛst-ki-me-lɑ̃ʒ')
    end
    it 'mots_dierese sans dierese: true : diérèse seule, aucun e compté' do
      expect(described_class.scander_ligne(vers,
                                           mots_dierese: ['alouettes']).phones).to eq('le-za-lu-ɛt-lɛst-ki-me-lɑ̃ʒ')
    end
    it 'les deux se combinent (lecture à 10 syllabes)' do
      r = described_class.scander_ligne(vers, mots_e: %w[alouettes lestes], mots_dierese: ['alouettes'])
      expect(r).to have_attributes(phones: 'le-za-lu-ɛ-tə-lɛs-tə-ki-me-lɑ̃ʒ', syllabes: 10)
    end
  end

  describe 'liaison imposée ou ôtée mot à mot (mots_lies, mots_delies)' do
    before do
      stub_espeak('en fumant une cigarette' => 'ɑ̃fymɑ̃ynsigaʁɛt', 'les amis sont ici' => 'lezamisɔ̃tisi',
                  'avec un ami' => 'avɛkœ̃nami', 'des amis, ici' => 'dezamiisi')
    end

    it 'mots_lies : la consonne finale muette fait liaison, sans changer le compte' do
      r = described_class.scander_ligne('en fumant une cigarette', mots_lies: ['fumant'])
      expect(r).to have_attributes(phones: 'ɑ̃-fy-mɑ̃-tyn-si-ga-ʁɛt', syllabes: 7)
    end
    it 'mots_delies : la liaison d’espeak-ng est ôtée' do
      expect(described_class.scander_ligne('les amis sont ici', mots_delies: %w[les sont]).phones)
        .to eq('le-a-mi-sɔ̃-i-si')
    end
    it 'un mot fini par un son consonne, ou suivi d’une pause, ne change pas' do
      expect(described_class.scander_ligne('avec un ami', mots_lies: ['avec']).phones).to eq('a-vɛk-œ̃-na-mi')
      expect(described_class.scander_ligne('des amis, ici', mots_lies: ['amis']).phones).to eq('de-za-mi-i-si')
    end
  end

  describe 'synérèse de « i » lu voyelle, e interne devant voyelle, -ies en liaison' do
    it '« rien » lu « iɛ̃ » par espeak-ng reste une syllabe (synérèse) ; prier, client gardent la diérèse' do
      stub_espeak('ne nous révèle rien' => 'nənuʁevɛlʁiɛ̃', 'il faut prier' => 'ilfopʁie',
                  'la date choisie au fond' => 'ladatʃwaziofɔ̃')
      expect(plain('ne nous révèle rien').phones).to eq('nə-nu-ʁe-vɛl-ʁjɛ̃')
      expect(plain('il faut prier').phones).to eq('il-fo-pʁi-e')
      expect(plain('la date choisie au fond').phones).to eq('la-dat-ʃwa-zi-o-fɔ̃')
    end
    it 'e interne muet devant une voyelle (asseoir -> a-swaʁ)' do
      stub_espeak('je vais m’asseoir' => 'ʒəvɛmaswaʁ')
      expect(process('je vais m’asseoir', mode: :contemporain).phones).to eq('ʒə-vɛ-ma-swaʁ')
    end
    it 'pas de schwa après -ies devant la liaison (philosophies orientales)' do
      stub_espeak('les philosophies orientales' => 'lefilozofizoʁjɑ̃tal',
                  'les langues anciennes' => 'lelɑ̃gəzɑ̃sjɛn')
      expect(process('les philosophies orientales', mode: :contemporain).phones).to eq('le-fi-lo-zo-fi-zo-ʁjɑ̃-tal')
      expect(described_class.scander_ligne('les langues anciennes', dierese: true, compter_e_muet: true).phones)
        .to eq('le-lɑ̃-gə-zɑ̃-si-jɛn')
    end
  end

  describe '« ou » + e (mouette, alouettes, jouer, fouet)' do
    it 'contemporain : le glide w garde la voyelle du e, pas de schwa fantôme' do
      stub_espeak('la mouette' => 'lamwɛt', 'les alouettes lestes qui mélangent' => 'lezalwɛtlɛstkimelɑ̃ʒ')
      expect(plain('la mouette').phones).to eq('la-mwɛt')
      expect(plain('les alouettes lestes qui mélangent').phones)
        .to eq('le-za-lwɛt-lɛst-ki-me-lɑ̃ʒ')
    end
    it 'classique : diérèse ou+e (« les alouettes lestes qui mélangent » -> 10)' do
      stub_espeak('les alouettes lestes qui mélangent' => 'lezalwɛtlɛstkimelɑ̃ʒ')
      r = described_class.scander_ligne('les alouettes lestes qui mélangent', dierese: true, compter_e_muet: true)
      expect(r).to have_attributes(phones: 'le-za-lu-ɛ-tə-lɛs-tə-ki-me-lɑ̃ʒ', syllabes: 10)
    end
    it 'classique : « fouet » reste monosyllabe, « ouest » aussi' do
      stub_espeak('le fouet' => 'ləfwɛ', 'ouest' => 'wɛst', 'jouer' => 'ʒwe')
      expect(described_class.scander_ligne('le fouet', dierese: true).phones).to eq('lə-fwɛ')
      expect(described_class.scander_ligne('ouest', dierese: true).phones).to eq('wɛst')
      expect(described_class.scander_ligne('jouer', dierese: true).phones).to eq('ʒu-e')
    end
  end

  describe 'diérèse ciblée et e des -re en mode classique (mots_candidats_plus_un)' do
    it 'diérèse du « ou » devant « é » (dénoué -> dé-nu-é, 12 syllabes)' do
      stub_espeak('Et voici dénoué le fil de mes pensées;' => 'evwasidenweləfildəmepɑ̃se')
      r = described_class.traiter_ligne('Et voici dénoué le fil de mes pensées;', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('e-vwa-si-de-nu-e-lə-fil-də-me-pɑ̃-se')
    end
    it 'classique ciblé — e de « gloire » compté (gloi-re -> glwa-ʁə), 12 syllabes sans diérèse' do
      stub_espeak('Macbeth règne ; il est plein de gloire. Macbeth, roi,' => 'məkbɛtʁɛɲilɛplɛ̃dəglwaʁməkbɛtʁwa')
      r = described_class.traiter_ligne('Macbeth règne ; il est plein de gloire. Macbeth, roi,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('mək-bɛt-ʁɛɲ-il-ɛ-plɛ̃-də-glwa-ʁə-mək-bɛt-ʁwa')
    end
    it 'classique ciblé — e de « encore » compté (kɔ-ʁə), 12 syllabes' do
      stub_espeak('Sous l’azur, un peu pâle encore, les buissons' => 'sulazyʁœ̃pøpalɑ̃kɔʁlebyisɔ̃')
      r = described_class.traiter_ligne('Sous l’azur, un peu pâle encore, les buissons', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('su-la-zyʁ-œ̃-pø-pal-ɑ̃-kɔ-ʁə-le-byi-sɔ̃')
    end
    it 'classique ciblé — diérèse i+u de « médium » (me-di-jɔm), 12 syllabes' do
      stub_espeak('La flûte au médium a des accents voilés' => 'laflytomedjɔmadezaksɑ̃vwale')
      r = described_class.traiter_ligne('La flûte au médium a des accents voilés', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('la-flyt-o-me-di-jɔ-ma-de-zak-sɑ̃-vwa-le')
    end
  end

  describe 'règles 0.1.5 : -ce/-ge/-que/-gue comptés, -ent de 3e pl., diérèses u+a / ou+i ciblées, y-glide' do
    it 'classique — e de « Pâques » compté (pâ-ques), 12 syllabes' do
      stub_espeak('La nature s’éveille, et c’est Pâques-fleuries!' => 'lanatyʁsevɛjesɛpakfløʁi')
      r = described_class.traiter_ligne('La nature s’éveille, et c’est Pâques-fleuries!', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('la-na-ty-ʁə-se-vɛj-e-sɛ-pa-kə-flø-ʁi')
    end

    it 'classique — e de « algue » compté (al-gue), 12 syllabes' do
      stub_espeak('Ne sent point le baiser de l’algue qui le frôle.' => 'nəsɑ̃pwɛ̃ləbɛzedəlalgkiləfʁol')
      r = described_class.traiter_ligne('Ne sent point le baiser de l’algue qui le frôle.', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('nə-sɑ̃-pwɛ̃-lə-bɛ-ze-də-lal-gə-ki-lə-fʁol')
    end

    it 'classique — e de « vagues » compté (va-gues), 12 syllabes' do
      stub_espeak('Les vagues me crachaient leur écume au visage!...' => 'levagməkʁaʃɛlœʁekymovizaʒ')
      r = described_class.traiter_ligne('Les vagues me crachaient leur écume au visage!...', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('le-va-gə-mə-kʁa-ʃɛ-lœʁ-e-kym-o-vi-zaʒ')
    end

    it 'classique — e de « Cantique » compté (can-ti-que), 12 syllabes' do
      stub_espeak('Rosaire des baisers : Cantique des cantiques!' => 'ʁozɛʁdebɛzekɑ̃tikdekɑ̃tik')
      r = described_class.traiter_ligne('Rosaire des baisers : Cantique des cantiques!', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('ʁo-zɛ-ʁə-de-bɛ-ze-kɑ̃-ti-kə-de-kɑ̃-tik')
    end

    it 'classique — e de « calices » compté (ca-li-ces), 12 syllabes' do
      stub_espeak('Vois ces calices blancs, ces corolles vermeilles,' => 'vwasekalisblɑ̃sekoʁɔlvɛʁmɛj')
      r = described_class.traiter_ligne('Vois ces calices blancs, ces corolles vermeilles,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('vwa-se-ka-li-sə-blɑ̃-se-ko-ʁɔ-lə-vɛʁ-mɛj')
    end

    it 'classique — e de « rouges » compté (rou-ges), 12 syllabes' do
      stub_espeak('Les gris aux rouges vifs, la corolle déclose' => 'legʁioʁuʒviflakoʁɔldeklɔz')
      r = described_class.traiter_ligne('Les gris aux rouges vifs, la corolle déclose', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('le-gʁi-o-ʁu-ʒə-vif-la-ko-ʁɔ-lə-de-klɔz')
    end

    it 'classique — e de « jonque » compté (jon-que), 12 syllabes' do
      stub_espeak('Lance une jonque fine arrondissant ses voiles.' => 'lɑ̃synʒɔ̃kfinaʁɔ̃disɑ̃sevwal')
      r = described_class.traiter_ligne('Lance une jonque fine arrondissant ses voiles.', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('lɑ̃s-y-nə-ʒɔ̃-kə-fin-a-ʁɔ̃-di-sɑ̃-se-vwal')
    end

    it 'classique — -ent prononcé de « t’arrivent » (3e pl.), 12 syllabes' do
      stub_espeak('Nos cris et nos clameurs t’arrivent en murmures;' => 'nokʁienoklamœʁtaʁivtɑ̃myʁmyʁ')
      r = described_class.traiter_ligne('Nos cris et nos clameurs t’arrivent en murmures;', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('no-kʁi-e-no-kla-mœʁ-ta-ʁi-vɑ̃-ɑ̃-myʁ-myʁ')
    end

    it 'classique — -ent prononcé de « surgissent » (3e pl.), 12 syllabes' do
      stub_espeak('Surgissent à foison. — Savamment, il oppose' => 'syʁʒistafwazɔ̃savamɑ̃ilɔpɔz')
      r = described_class.traiter_ligne('Surgissent à foison. — Savamment, il oppose', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('syʁ-ʒi-sɑ̃-a-fwa-zɔ̃-sa-va-mɑ̃-il-ɔ-pɔz')
    end

    it 'classique — diérèse ciblée u+a de « suaves » (su-a-ves), 12 syllabes' do
      stub_espeak('Les suaves aveux dont la langueur enjôle' => 'lesyavzavødɔ̃lalɑ̃gœʁɑ̃ʒol')
      r = described_class.traiter_ligne('Les suaves aveux dont la langueur enjôle', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('le-sy-a-və-za-vø-dɔ̃-la-lɑ̃-gœʁ-ɑ̃-ʒol')
    end

    it 'classique — diérèse ciblée u+a de « muaient » (mu-a-ient), 12 syllabes' do
      stub_espeak('Les sèves se muaient lentement en dictâmes.' => 'lesɛvsəmyɛlɑ̃tmɑ̃ɑ̃diktam')
      r = described_class.traiter_ligne('Les sèves se muaient lentement en dictâmes.', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('le-sɛ-və-sə-my-ɛ-lɑ̃-tə-mɑ̃-ɑ̃-dik-tam')
    end

    it 'classique — diérèse ciblée ou+i de « épanoui » (é-pa-nou-i), 12 syllabes' do
      stub_espeak('Avons épanoui la fleur, mûri le fruit,' => 'avɔ̃zepanwilaflœʁmyʁiləfʁyi')
      r = described_class.traiter_ligne('Avons épanoui la fleur, mûri le fruit,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('a-vɔ̃-ze-pa-nu-i-la-flœʁ-my-ʁi-lə-fʁyi')
    end

    it 'classique — diérèse ciblée ou+i de « épanouit » (é-pa-nou-it), 12 syllabes' do
      stub_espeak('Elle s’épanouit dans ses béatitudes.' => 'ɛlsepanwidɑ̃sebeatityd')
      r = described_class.traiter_ligne('Elle s’épanouit dans ses béatitudes.', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('ɛ-lə-se-pa-nu-i-dɑ̃-se-be-a-ti-tyd')
    end

    it 'y-glide — pas d’élision devant « Yosen » (peintre -> pein-tʁə), 12 syllabes' do
      stub_espeak('Le bon peintre Yosen a, dès l’aurore rose,' => 'ləbɔ̃pɛ̃tʁjozɛnadɛloʁɔʁʁɔz')
      r = described_class.traiter_ligne('Le bon peintre Yosen a, dès l’aurore rose,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('lə-bɔ̃-pɛ̃-tʁə-jo-zɛ-na-dɛ-lo-ʁɔ-ʁə-ʁɔz')
    end

    it 'y-glide — liaison conservée devant « yeux » (les yeux -> le-zjø), vers aligné' do
      stub_espeak('Comme dans tes yeux clairs, ô douce beauté blonde!' => 'kɔmdɑ̃tezjøklɛʁodusboteblɔ̃d')
      r = described_class.traiter_ligne('Comme dans tes yeux clairs, ô douce beauté blonde!', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('kɔ-mə-dɑ̃-te-zjø-klɛʁ-o-du-sə-bo-te-blɔ̃d')
    end

    it 'glide_y? / liaison_initiale? : y suivi d’une voyelle est un /j/' do
      expect(described_class.glide_y?('yeux')).to be true
      expect(described_class.glide_y?('Yosen')).to be true
      expect(described_class.glide_y?('vas')).to be false
      expect(described_class.initiale_vocalique?('yeux')).to be false # bloque l’élision
      expect(described_class.liaison_initiale?('yeux')).to be true # mais liaison z/s
      expect(described_class.elide_devant?('yeux')).to be false
    end
  end

  describe 'pluriel en -es/-eux : e muet prononcé avec liaison devant une voyelle (pluriel_e_muet?)' do
    it '« nouvelles amours » -> 5 en classique, 4 en lecture de base contemporaine (règle 1.3)' do
      stub_espeak('nouvelles amours' => 'nuvɛlzamuʁ')
      r = process('nouvelles amours', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 5)
      expect(r.phones).to eq('nu-vɛ-lə-za-muʁ')
      r2 = plain('nouvelles amours')
      expect(r2).to have_attributes(aligne: true, syllabes: 4)
      expect(r2.phones).to eq('nu-vɛl-za-muʁ')
    end

    it 'les déterminants en -es gardent leur e de liaison même en contemporain (« les yeux » -> 2)' do
      stub_espeak('les yeux' => 'lezjø')
      r = process('les yeux', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 2)
      expect(r.phones).to eq('le-zjø')
    end

    it '« des âmes hautaines » -> de-za-mə-o-tɛn (5 syllabes, contexte classique)' do
      stub_espeak('des âmes hautaines' => 'dezamotɛn')
      r = process('des âmes hautaines', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 5)
      expect(r.phones).to eq('de-za-mə-o-tɛn')
    end

    it 'le singulier élide toujours : « la table amie » -> la-tabl-a-mi (4 syllabes)' do
      stub_espeak('la table amie' => 'latablami')
      r = process('la table amie')
      expect(r).to have_attributes(aligne: true, syllabes: 4)
      expect(r.phones).to eq('la-tabl-a-mi')
    end

    it 'devant une consonne le pluriel garde son e en classique (règle 1.2) : « tables blanches » -> 3 syllabes' do
      stub_espeak('tables blanches' => 'tablblɑ̃ʃ')
      r = process('tables blanches', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 3)
      expect(r.phones).to eq('ta-blə-blɑ̃ʃ')
    end

    it 'mode contemporain, le pluriel perd aussi son e devant une consonne : 2 syllabes' do
      stub_espeak('tables blanches' => 'tablblɑ̃ʃ')
      r = plain('tables blanches')
      expect(r).to have_attributes(aligne: true, syllabes: 2)
      expect(r.phones).to eq('tabl-blɑ̃ʃ')
    end

    it 'pluriel_e_muet? : -es/-eux après une consonne (y compris qu/gu), pas le singulier' do
      expect(described_class.pluriel_e_muet?('nouvelles')).to be true
      expect(described_class.pluriel_e_muet?('âmes')).to be true
      expect(described_class.pluriel_e_muet?('jusques')).to be true
      expect(described_class.pluriel_e_muet?('fatigues')).to be true
      expect(described_class.pluriel_e_muet?('table')).to be false
      expect(described_class.pluriel_e_muet?('amie')).to be false
    end
  end

  describe 'e muet prononcé devant une pause en alexandrine (pause_e, mode classique uniquement)' do
    it 'classique — « Dites, sans l’accuser de chercher un esclave, » -> 12 syllabes (di-tə)' do
      stub_espeak('Dites, sans l’accuser de chercher un esclave,' => 'ditsɑ̃lakyzedəʃɛʁʃeœ̃nɛsklav')
      r = described_class.traiter_ligne('Dites, sans l’accuser de chercher un esclave,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to eq('di-tə-sɑ̃-la-ky-ze-də-ʃɛʁ-ʃeʁ-œ̃-nɛ-sklav')
    end

    it 'mode :contemporain : la virgule silencie le e caduc, « de » garde son e fixe (11 syllabes)' do
      stub_espeak('Dites, sans l’accuser de chercher un esclave,' => 'ditsɑ̃lakyzedəʃɛʁʃeœ̃nɛsklav')
      r = process('Dites, sans l’accuser de chercher un esclave,', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 11)
      expect(r.phones).to eq('dit-sɑ̃-la-ky-ze-də-ʃɛʁ-ʃeʁ-œ̃-nɛ-sklav')
    end

    it 'classique — un octosyllabe n’est PAS forcé à 12 (« Ô lâche ! Et peut-être demain, » -> 8)' do
      stub_espeak('Ô lâche ! Et peut-être demain,' => 'olaʃepøɛtʁdəmɛ̃')
      r = described_class.traiter_ligne('Ô lâche ! Et peut-être demain,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('o-laʃ-e-pø-ɛ-tʁə-də-mɛ̃')
    end
  end

  describe 'Resultat#etendues_mots (spans mot -> syllabes pour les outils en aval)' do
    it 'découpe « la table ronde » en spans 0 / 1-2 / 3 (contexte classique)' do
      stub_espeak('la table ronde' => 'latablʁɔ̃d')
      r = process('la table ronde', mode: :classique)
      expect(r.etendues_mots).to eq([
                                      { mot: 'la', debut: 0, fin: 0 },
                                      { mot: 'table', debut: 1, fin: 2 },
                                      { mot: 'ronde', debut: 3, fin: 3 }
                                    ])
    end

    it 'ne vole pas la voyelle initiale du mot suivant (« cerveau alors » -> sɛʁ-vo | a-lɔʁ)' do
      stub_espeak('cerveau alors' => 'sɛʁvoalɔʁ')
      r = process('cerveau alors', mode: :contemporain)
      expect(r).to have_attributes(aligne: true, syllabes: 4)
      expect(r.phones).to eq('sɛʁ-vo-a-lɔʁ')
      expect(r.etendues_mots).to eq([
                                      { mot: 'cerveau', debut: 0, fin: 1 },
                                      { mot: 'alors', debut: 2, fin: 3 }
                                    ])
    end

    it "un fragment sans noyau (« l' ») a un span vide (last < first)" do
      stub_espeak('l’accuser de chercher' => 'lakyzedəʃɛʁʃe')
      r = process('l’accuser de chercher', mode: :classique)
      expect(r.etendues_mots.first).to eq({ mot: 'l', debut: 0, fin: -1 })
      expect(r.etendues_mots[1][:mot]).to eq('accuser')
      expect(r.etendues_mots.last).to eq({ mot: 'chercher', debut: 4, fin: 5 })
    end

    it 'vaut nil en repli (non aligné)' do
      stub_espeak('zzzz qqqq' => 'zɛdqɛk')
      r = process('zzzz qqqq')
      expect(r.aligne).to be false
      expect(r.etendues_mots).to be_nil
    end
  end

  describe 'segmentation des groupes voyelle+glide (marquer_syllabes)' do
    it 'coupe « nuit est » en nyi-ɛ (glide « yi » = noyau, pas un glide sauté)' do
      stub_espeak('Prince ! il faut en finir, — cette nuit est glacée,' => 'pʁɛ̃silfotɑ̃finiʁsɛtnyiɛglase')
      r = process('Prince ! il faut en finir, — cette nuit est glacée,', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones.split('-').size).to eq(12)
      expect(r.phones).to eq('pʁɛ̃s-il-fo-tɑ̃-fi-niʁ-sɛ-tə-nyi-ɛ-gla-se')
    end
  end

  describe 'famille « muet » : le « ue » vaut /y.ɛ/ (hiatus)' do
    it '« brisée, muette de souffrance » -> mu-ɛ-tə (3 syllabes), 8 au total (contexte classique)' do
      stub_espeak('brisée, muette de souffrance' => 'bʁizemyɛtdəsufʁɑ̃s')
      r = process('brisée, muette de souffrance', mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 8)
      expect(r.phones).to eq('bʁi-ze-my-ɛ-tə-də-su-fʁɑ̃s')
    end

    it 'mode contemporain : e caduc de « muette » non compté, mais « de » garde son e fixe (7)' do
      stub_espeak('brisée, muette de souffrance' => 'bʁizemyɛtdəsufʁɑ̃s')
      r = plain('brisée, muette de souffrance')
      expect(r).to have_attributes(aligne: true, syllabes: 7)
      expect(r.phones).to eq('bʁi-ze-my-ɛt-də-su-fʁɑ̃s')
    end

    it '« muet » seul en fin de vers -> mu-ɛ (2 syllabes, e final non compté)' do
      stub_espeak('muet' => 'myɛ')
      r = process('muet')
      expect(r).to have_attributes(aligne: true, syllabes: 2)
      expect(r.phones).to eq('my-ɛ')
    end
  end

  describe 'backend phonemizer_ffi' do
    # Les deux backends définissent le module Phonemizer : on les exécute
    # chacun dans un sous-processus et on compare leurs sorties brutes. Le
    # sous-processus sort de l'environnement de Bundler : le gem phonemizer,
    # installé à part, n'est pas dans le Gemfile.
    def backend_output(which)
      req = which == :ffi ? 'phonemizer_ffi' : 'phonemizer'
      prog = <<~RUBY
        require #{req.inspect}
        ARGF.each_line do |l|
          l = l.chomp
          next if l.strip.empty?
          puts Phonemizer.phonemize(l, language: "fr").inspect
        end
      RUBY
      lancer = -> { Open3.capture3('ruby', '-e', prog, stdin_data: BACKEND_LINES.join("\n")) }
      out, _err, st = defined?(Bundler) ? Bundler.with_unbundled_env(&lancer) : lancer.call
      st.success? ? out : nil
    end

    it 'donne exactement la même IPA que le gem phonemizer (drop-in)' do
      ffi = backend_output(:ffi)
      gem = backend_output(:gem)
      skip 'ffi/libespeak-ng indisponible' if ffi.nil?
      skip 'gem phonemizer indisponible' if gem.nil?
      expect(ffi).to eq(gem)
    end

    it "Scansion.espeak utilise le backend FFI quand disponible et nettoie l'IPA" do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      expect(described_class.espeak('la belle table')).to eq('labɛltabl')
      expect(described_class.instance_variable_get(:@ffi_unavailable)).to be_nil
    end

    # Les sons eux-mêmes, avec le vrai backend : les specs d'entree_espeak ne
    # voient que le texte envoyé. Un trait d'union laissé après s, x ou z doit
    # rester une coupure pour phonemizer_ffi, sinon la liaison revient
    # (aʁkzɑ̃sjɛl).
    it 'ne fait pas de fausse liaison dans un composé (arcs-en-ciel)' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'arcs-en-ciel' => 'aʁkɑ̃sjɛl', 'porcs-épics' => 'pɔʁkepik', 'guets-apens' => 'gɛapɛn',
        'nez-à-nez' => 'neane', 'Jules-Antoine' => 'ʒylɑ̃twan' }.each do |mot, ipa|
        expect(described_class.espeak(mot)).to eq(ipa), mot
      end
    end

    it 'fait la liaison des composés qui la demandent (États-Unis)' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'États-Unis' => 'etazyni', 'quelques-uns' => 'kɛlkəzœ̃', 'beaux-arts' => 'bozaʁ',
        'vis-à-vis' => 'vizavi', 'peut-être' => 'pøtɛtʁ' }.each do |mot, ipa|
        expect(described_class.espeak(mot)).to eq(ipa), mot
      end
    end

    # Mots français qu'espeak-ng lit à l'anglaise (LUS_EN_FRANCAIS) et
    # pluriels d'emprunts : vrai backend, car tout tient à ce qu'il lit.
    it 'lit en français les mots français qu’espeak-ng lit à l’anglaise' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'Le dos au mur' => 'lə-do-o-myʁ', 'dos à dos' => 'do-a-do',
        'les embruns' => 'le-zɑ̃-bʁœ̃', 'des cheveux bruns' => 'de-ʃə-vø-bʁœ̃', 'les emprunts' => 'le-zɑ̃-pʁœ̃',
        'elle coud, il moud' => 'ɛl-ku-il-mu', 'tu recouds' => 'ty-ʁə-ku',
        'les semailles' => 'le-sə-maj',
        'nous traversons' => 'nu-tʁa-vɛʁ-sɔ̃', 'versons, valsons' => 'vɛʁ-sɔ̃-val-sɔ̃',
        'il vécut, elle survécut' => 'il-ve-ky-ɛl-syʁ-ve-ky',
        'le pontife' => 'lə-pɔ̃-tif', 'les califes' => 'le-ka-lif',
        'un goût insipide' => 'œ̃-gu-ɛ̃-si-pid', 'des bipèdes' => 'de-bi-pɛd',
        'le spleen' => 'lə-splin', 'un oued' => 'œ̃-nwɛd', 'un lied' => 'œ̃-lid',
        'le puzzle' => 'lə-pœzl' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
    end

    it 'garde les majuscules de la réécriture (Dos, DOS, PONTIFE)' do
      expect(described_class.send(:lire_en_francais, 'Dos, DOS, dos')).to eq('Dau, DAU, dau')
      expect(described_class.send(:lire_en_francais, 'PONTIFE, Emprunts')).to eq('PONTIFFE, Emprhunts')
    end

    it 'ne touche pas les mots voisins (ados, brun, life, pensons)' do
      texte = 'les ados, un brun, life, knife, nous pensons, il vécu, le cou'
      expect(described_class.send(:lire_en_francais, texte)).to eq(texte)
    end

    it 'lit le pluriel d’un emprunt comme son singulier (parkings, halls, tramways)' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'les parkings' => 'le-pɑʁ-kiŋ', 'des halls' => 'de-hɔl', 'des pulls' => 'de-pul',
        'des tanks' => 'de-taŋk', 'les tramways' => 'le-tʁa-mwɛ', 'des oueds' => 'de-zwɛd',
        'les spleens' => 'le-splin' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
    end

    it 'garde le s de « blues », des mots courts et des mots en -ss' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      expect(described_class.espeak('le blues')).to eq('ləbluz')
      expect(described_class.espeak('les news')).to eq('lenjuz')
      expect(described_class.espeak('un express')).to eq('œ̃ɛkspʁɛs')
    end

    it 'lit les emprunts en -er, -nk et « ee » à la française (bunker, tank, week-end)' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'un bunker' => 'œ̃-baŋ-kœʁ', 'le poker' => 'lə-po-kœʁ', 'un tank' => 'œ̃-taŋk',
        'le tweed' => 'lə-twid', 'la banque' => 'la-bɑ̃k',
        'aimer et chanter' => 'ɛ-meʁ-e-ʃɑ̃-te' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
    end

    it 'lit à la française toundra, les noms en -y, -old, -fred, « gh »' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'la toundra' => 'la-tun-dʁa', 'Valéry et Rémy' => 'va-le-ʁi-e-ʁe-mi',
        'Henry à Nancy' => 'ɑ̃-ʁi-a-nɑ̃-si', 'Neuilly, Chantilly' => 'nœ-ji-ʃɑ̃-ti-ji',
        'mon papy' => 'mɔ̃-pa-pi', 'les dandys' => 'le-dɑ̃-di',
        'Léopold et Alfred' => 'le-o-pɔl-de-al-fʁɛd', 'un maghrébin' => 'œ̃-ma-gʁe-bɛ̃' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
      expect(described_class.send(:lire_en_francais, 'my, by, why, Vichy')).to eq('my, by, why, Vichi')
    end

    it 'garde le l de Piccadilly et de Billy, que « -illi » ferait lire comme Chantilly' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'Je redescends Piccadilly à pied' => 'ʒə-ʁə-dɛ-sɑ̃-pi-ka-di-li-a-pje',
        'Billy et Willy' => 'bi-li-e-wi-li', 'un air de rockabilly' => 'œ̃-nɛʁ-də-ʁɔ-ka-bi-li',
        'de Gentilly à Chantilly' => 'də-ʒɑ̃-ti-ji-a-ʃɑ̃-ti-ji' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
      expect(described_class.send(:lire_en_francais, 'BILLY, Piccadillys, hillbilly, Debilly'))
        .to eq('BILI, Piccadilis, hillbili, Debilli')
    end

    it 'dit en une syllabe les diphtongues d’un mot lu à l’anglaise (steak, bye, wifi, Facebook)' do
      skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
      { 'un steak et un cake' => 'œ̃-stɛk-e-œ̃-kɛk', 'bye-bye' => 'baj-baj', 'le wifi' => 'lə-waj-faj',
        'Simone Weil' => 'si-mɔn-wajl', 'sur Facebook' => 'syʁ-fɛs-buk', 'Broadway' => 'bʁɔ-dwɛ',
        # a + j d'un mot français : « oy », et le e final devant « ailleurs »
        'voyez le foyer' => 'vwa-je-lə-fwa-je',
        'Son âme ailleurs éprise' => 'sɔ̃-nam-a-jœʁ-ze-pʁiz' }.each do |vers, phones|
        r = plain(vers)
        expect([r.aligne, r.phones]).to eq([true, phones]), vers
      end
    end

    it 'lit à la française les noms en -med, Saint-Cloud, solder, Lear et « aʊ »' do
      phones = ->(vers) { Scansion.scander_ligne(vers).phones }
      expect(phones.call('Mohammed')).to eq('mo-a-mɛd')
      expect(phones.call('Ahmed')).to eq('a-mɛd')
      expect(phones.call('à Saint-Cloud')).to eq('a-sɛ̃-klu')
      expect(phones.call('il faut solder')).to eq('il-fo-sɔl-de')
      expect(phones.call('Shakespeare et Lear')).to eq('ʃɛk-spiʁ-e-liʁ')
      expect(phones.call('Ezra Pound')).to eq('ə-zʁa-pawnd')
      expect(phones.call('le cloud')).to eq('lə-klawd')
      expect(phones.call('le premier cavalier')).to eq('lə-pʁə-mje-ka-va-lje')
      expect(phones.call('sur Wikipédia on lit')).to eq('syʁ-wi-ki-pɛ-dja-ɔ̃-li')
      expect(phones.call('il cria')).to eq('il-kʁi-a')
    end

    it 'ne touche aux diphtongues que dans un passage lu à l’anglaise' do
      expect(described_class.nettoyer_ipa('(en)steɪk(fr) kʁeə (en)laɪt')).to eq('stɛkkʁeəlajt')
    end

    context 'quand le backend FFI lève une erreur' do
      before do
        skip 'ffi/libespeak-ng indisponible' if backend_output(:ffi).nil?
        described_class.espeak('la belle table') # charge le backend
      end

      after { described_class.instance_variable_set(:@ffi_unavailable, nil) }

      it "laisse passer l'erreur d'un appelant (Timeout à classe d'erreur) sans écarter le backend" do
        interruption = Class.new(StandardError)
        allow(Phonemizer).to receive(:phonemize).and_raise(interruption)
        expect { described_class.espeak('la table ronde') }.to raise_error(interruption)
        expect(described_class.instance_variable_get(:@ffi_unavailable)).to be_nil
      end

      it 'écarte le backend refusé par espeak-ng (Phonemizer::Error) et passe au repli' do
        allow(Phonemizer).to receive(:phonemize).and_raise(Phonemizer::Error, 'espeak_Initialize failed')
        allow(described_class).to receive(:phonemizer_gem).and_return('labɛltabl')
        expect(described_class.espeak('la belle table')).to eq('labɛltabl')
        expect(described_class.instance_variable_get(:@ffi_unavailable)).to be(true)
      end
    end
  end

  describe 'tirage contextuel vers le mètre (traiter_lignes, mode plain)' do
    it "compte l'e caduc d'un vers hors mètre quand les voisins sont unanimes (octosyllabe)" do
      stub_espeak(
        'les gouttes du dernier envol' => 'legutdydɛʁnjeʁɑ̃vɔl',
        'ciselant le cristal orange' => 'sizlɑ̃ləkʁistaloʁɑ̃ʒ',
        'du nœud de l’horizon' => 'dynødəloʁizɔ̃',
        'font un reflet sur ta peau d’ange' => 'fɔ̃tœ̃ʁəflɛsyʁtapodɑ̃ʒ',
        'duveteuse à partir du col' => 'dyvtøzapaʁtiʁdykɔl'
      )
      lines = ['les gouttes du dernier envol', 'ciselant le cristal orange',
               'du nœud de l’horizon', 'font un reflet sur ta peau d’ange',
               'duveteuse à partir du col']
      res = described_class.traiter_lignes(lines, mode: :contemporain)
      # compte plain = 7 (gouttes -> gut), tiré à 8 par le contexte octosyllabe
      expect(res[0].syllabes).to eq(8)
      expect(res[0].phones).to eq('le-gu-tə-dy-dɛʁ-njeʁ-ɑ̃-vɔl')
      expect(res[1].syllabes).to eq(8)
    end

    it 'ne tire pas un vers déjà sur un mètre (« mon père dormait » -> 8, pɛʁ)' do
      stub_espeak('mon père dormait dessous mes pieds' => 'mɔ̃pɛʁdɔʁmɛdəsumepje',
                  'dessous mon âme leur histoire' => 'dəsumɔ̃namlœʁistwaʁ',
                  'morte, je t’ai vite oubliée' => 'mɔʁtʒətivublie')
      lines = ['morte, je t’ai vite oubliée', 'mon père dormait dessous mes pieds',
               'dessous mon âme leur histoire']
      res = described_class.traiter_lignes(lines, mode: :contemporain)
      expect(res[1].syllabes).to eq(8) # -re singulier devant 2 consonnes : e muet (1.2 b)
      expect(res[1].phones).to eq('mɔ̃-pɛʁ-dɔʁ-mɛ-də-su-me-pje')
    end
  end

  describe 'Classique.schema_periodique / cibles_du_schema (motif de longueurs)' do
    it 'trouve la plus courte période et la longueur visée à chaque position' do
      # « Des violons » (3 à la 1re passe) vise le 4 que les autres vers de sa
      # position atteignent
      s = Scansion::Classique.schema_periodique([4, 3, 3, 4, 4, 3, 4, 4, 3, 4, 4, 3])
      expect(s).to eq(periode: 3, cibles: [4, 4, 3])
    end

    it 'vise la longueur où sont déjà le plus de vers, pas celle que des vers sur-comptés atteignent' do
      # octosyllabes dont deux vers sont comptés 9 à la 1re passe (graphie
      # ancienne, e compté) : la cible reste 8 (La Fontaine, Voiture)
      expect(Scansion::Classique.cible_de_position([8, 8, 8, 9, 9])).to eq(8)
      # à égalité, la longueur que le plus de vers atteignent (un vers à une
      # syllabe en dessous)
      expect(Scansion::Classique.cible_de_position([4, 3, 5, 4, 5])).to eq(5)
      expect(Scansion::Classique.cible_de_position([4, 7, 10])).to be_nil
    end

    it 'motif strophe + refrain (période plus longue que la strophe)' do
      motif = [5, 5, 7, 5, 5, 7, 7, 7]
      expect(Scansion::Classique.schema_periodique(motif * 3)).to eq(periode: 8, cibles: motif)
    end

    it 'laisse hors du motif un vers compté 0 (pas de mètre)' do
      s = Scansion::Classique.schema_periodique([4, 0, 3, 4, 0, 3, 4, 1, 3, 4, 0, 3])
      expect(s[:cibles]).to eq([4, 1, 3]) # le seul vers non nul de la position
    end

    it 'aucun motif dans un vers libre' do
      expect(Scansion::Classique.schema_periodique([12, 14, 14, 13, 12, 11, 10, 13, 11, 12, 9, 15])).to be_nil
    end

    it 'pas de cible pour un poème isométrique en mètre pair (règle générale de ligne_auto)' do
      expect(Scansion::Classique.cibles_du_schema([12] * 10)).to eq([nil] * 10)
      # mètre impair isométrique : le mètre est la cible
      expect(Scansion::Classique.cibles_du_schema([7, 7, 6] + [7] * 9)).to eq([7] * 12)
    end

    it 'traiter_lignes : chaque vers vise la longueur de sa position (diérèse de « violons »)' do
      stub_espeak('Les sanglots longs' => 'lesɑ̃glolɔ̃', 'Des violons' => 'devjolɔ̃',
                  "De l'automne" => 'dəlotɔn', 'Blessent mon cœur' => 'blɛsmɔ̃kœʁ',
                  "D'une langueur" => 'dynlɑ̃gœʁ', 'Monotone.' => 'monotɔn',
                  'Tout suffocant' => 'tusyfokɑ̃', 'Et blême, quand' => 'eblɛmkɑ̃',
                  "Sonne l'heure," => 'sɔnlœʁ', 'Je me souviens' => 'ʒəməsuvjɛ̃',
                  'Des jours anciens' => 'deʒuʁzɑ̃sjɛ̃', 'Et je pleure ;' => 'eʒəplœʁ')
      vers = ['Les sanglots longs', 'Des violons', "De l'automne", 'Blessent mon cœur',
              "D'une langueur", 'Monotone.', 'Tout suffocant', 'Et blême, quand',
              "Sonne l'heure,", 'Je me souviens', 'Des jours anciens', 'Et je pleure ;']
      expect(described_class.detecter_mode(vers)).to eq(:classique)
      res = described_class.traiter_lignes(vers)
      expect(res.map(&:syllabes)).to eq([4, 4, 3] * 4)
      expect(res[1].phones).to eq('de-vi-jo-lɔ̃')
      expect(res[10].phones).to eq('de-ʒuʁ-zɑ̃-sjɛ̃') # déjà à 4 : pas de diérèse
    end

    it 'corriger_cibles : M-2, M-1 et M+1 visent le mètre pair M, pas une strophe 5-5-7' do
      expect(Scansion::Classique.corriger_cibles([8, 8, 8, 7])).to eq([8, 8, 8, 8])
      expect(Scansion::Classique.corriger_cibles([12, 10, 12, 12, 13])).to eq([12] * 5)
      expect(Scansion::Classique.corriger_cibles([5, 5, 7])).to eq([5, 5, 7])
      expect(Scansion::Classique.corriger_cibles([12, 12, 8, 12])).to eq([12, 12, 8, 12])
      # M = mètre dominant du poème quand il y en a un : motif [9, 8] d'un
      # poème en octosyllabes
      expect(Scansion::Classique.corriger_cibles([9, 8], 8)).to eq([8, 8])
      expect(Scansion::Classique.corriger_cibles([9, 8])).to eq([9, 8])
    end
  end

  describe 'Classique : re-scan vers le mètre dominant (diérèses, règle 3.4)' do
    let(:alexandrins) do
      { 'Le soleil se couchait derrière les montagnes,' => 'ləsolɛjsəkuʃɛdɛʁjɛʁlemɔ̃tanj',
        'Et la nuit descendait sur les vastes campagnes,' => 'elanyidɛsɑ̃dɛsyʁlevastkɑ̃panj',
        'Le pâtre ramenait son troupeau vers le soir,' => 'ləpatʁʁamnɛsɔ̃tʁupovɛʁləswaʁ',
        'Et les oiseaux du soir chantaient au fond du bois.' => 'elezwazodyswaʁʃɑ̃tɛtofɔ̃dybwa' }
    end

    def poeme(vers, ipa)
      stub_espeak(alexandrins.merge(vers => ipa))
      lignes = alexandrins.keys
      described_class.traiter_lignes(lignes[0, 3] + [vers] + [lignes[3]], mode: :classique)[3]
    end

    it 'metre_dominant : mètre pair majoritaire, jamais impair' do
      expect(Scansion::Classique.metre_dominant([10, 12, 12, 12, 11])).to eq(12)
      expect(Scansion::Classique.metre_dominant([11, 11, 10, 11])).to be_nil
      expect(Scansion::Classique.metre_dominant([12, 12, 12])).to be_nil
    end

    it 'un vers à 10 parmi des alexandrins vise 12 : paire de diérèses usuelles' do
      r = poeme('Des vierges parmi les lueurs orientales', 'devjɛʁʒpaʁmilelyœʁzoʁjɑ̃tal')
      expect(r.phones).to eq('de-vjɛʁ-ʒə-paʁ-mi-le-ly-œʁ-zo-ʁi-jɑ̃-tal') # pas vi-jɛʁ
    end

    it 'un vers déjà pair ne scinde pas les synérèses usuelles (Dieu, bien)' do
      r = poeme('Dieu ! qui veux bien que de simples enfants', 'djøkivøbjɛ̃kədəsɛ̃plzɑ̃fɑ̃')
      expect(r.phones).to eq('djø-ki-vø-bjɛ̃-kə-də-sɛ̃-plə-zɑ̃-fɑ̃')
    end

    it '1re passe non alignée (louange -> lwɑ̃) : le re-scan a lieu quand même' do
      r = poeme("Et tantôt c'est louange, et tantôt c'est injure.", 'etɑ̃tosɛlwɑ̃ʒetɑ̃tosɛtɛ̃ʒyʁ')
      expect(r.phones).to eq('e-tɑ̃-to-sɛ-lu-ɑ̃ʒ-e-tɑ̃-to-sɛ-tɛ̃-ʒyʁ')
    end

    it 'diérèses ciblées nouvelles : ruine (u+i lexical), tuer (u+e), hier (en dernier)' do
      stub_espeak('Le Tibre a sur ses bords des ruines qui font' => 'lətibʁasyʁsebɔʁdeʁyinkifɔ̃',
                  'De vous faire tuer cette femme, sachant' => 'dəvufɛʁtyesɛtfamsaʃɑ̃')
      r = described_class.scander_ligne('Le Tibre a sur ses bords des ruines qui font',
                                        dierese: true, mots_dierese: ['ruines'], pause_e: true)
      expect(r.phones).to eq('lə-tibʁ-a-syʁ-se-bɔʁ-de-ʁy-i-nə-ki-fɔ̃')
      expect(Scansion::Classique.mots_candidats_plus_un('De vous faire tuer cette femme, sachant')).to include('tuer')
      expect(Scansion::Classique.mots_candidats_plus_un('Je vis hier des vierges et des lueurs').last).to eq('hier')
      expect(Scansion::Classique.mots_candidats_plus_un('des vierges et des lueurs')).to eq(%w[lueurs vierges])
    end
  end

  describe 'Classique.detecter_mode (détection du régime, mode :auto)' do
    it ':classique si >= 70 % des comptes (1re passe) tombent sur un mètre pair [6,8,10,12]' do
      expect(Scansion::Classique.detecter_mode([12, 12, 12, 11, 12, 8, 12])).to eq(:classique)
      expect(Scansion::Classique.detecter_mode([8, 8, 8, 8, 9])).to eq(:classique)
    end

    it ':contemporain sinon (comptes impairs / irréguliers)' do
      expect(Scansion::Classique.detecter_mode([7, 5, 9, 11, 7, 6, 5])).to eq(:contemporain)
      expect(Scansion::Classique.detecter_mode([12, 12, 7, 5])).to eq(:contemporain)
      expect(Scansion::Classique.detecter_mode([])).to eq(:contemporain)
      expect(Scansion::Classique.detecter_mode([nil, nil])).to eq(:contemporain)
    end

    it 'prend en compte les rimes strictes de fin de vers (à partir de 4 vers)' do
      # mètres pairs + rimes croisées (ABAB) -> classique
      expect(Scansion::Classique.detecter_mode([12] * 8, keys: %w[a b a b a b a b])).to eq(:classique)
      # mètres pairs + rimes plates (AABB) -> classique
      expect(Scansion::Classique.detecter_mode([8] * 10, keys: %w[a a b b a a b b a a])).to eq(:classique)
      # mètres pairs mais vers blanc (aucune rime) -> contemporain
      expect(Scansion::Classique.detecter_mode([12] * 8, keys: %w[a b c d e f g h])).to eq(:contemporain)
      # octosyllabes SANS rimes de fin de vers -> contemporain
      expect(Scansion::Classique.detecter_mode([8] * 10, keys: (1..10).map { |i| "k#{i}" })).to eq(:contemporain)
      # moins de 4 vers : le critère de rime ne s'applique pas (mètres seuls)
      expect(Scansion::Classique.detecter_mode([12, 12, 12], keys: %w[a b c])).to eq(:classique)
    end

    it 'motif de longueurs qui se répète (strophes à mètres mêlés) : classique, s’il rime' do
      # 4-4-3 tous les 3 vers (« Chanson d'automne ») : aucun mètre pair
      comptes = [4, 3, 3, 4, 4, 3, 4, 4, 3, 4, 4, 3]
      rimes = %w[a a b c c b d d e f f e]
      expect(Scansion::Classique.detecter_mode(comptes, keys: rimes)).to eq(:classique)
      # même motif sans rimes : contemporain
      expect(Scansion::Classique.detecter_mode(comptes, keys: (1..12).map { |i| "k#{i}" })).to eq(:contemporain)
    end

    it 'Classique.cle_rime : voyelle de la dernière syllabe jusqu’à la fin, nasales aplaties' do
      fake = ->(phones) { Struct.new(:phones).new(phones) }
      expect(Scansion::Classique.cle_rime(fake.call('ka-ʁe'))).to eq('e') # carrée
      expect(Scansion::Classique.cle_rime(fake.call('a-ʁɛ-te'))).to eq('e') # arrêté
      expect(Scansion::Classique.cle_rime(fake.call('am'))).to eq('a') # âme
      expect(Scansion::Classique.cle_rime(fake.call('pɔʁ'))).to eq('ɔʁ') # port
    end

    it 'traiter_lignes en :auto applique le régime détecté à tout le texte' do
      stub_espeak('la belle table ronde' => 'labɛltablʁɔ̃d')
      # 1re passe : 6 (pair) -> :classique -> e muet compté -> 6
      rs = described_class.traiter_lignes(['la belle table ronde'] * 3)
      expect(rs.map(&:syllabes)).to eq([6, 6, 6])
      expect(rs.first.phones).to eq('la-bɛ-lə-ta-blə-ʁɔ̃d')
    end
  end

  describe 'régressions (revue de code)' do
    it 'scander_ligne respecte mute_e_words même sans cache' do
      stub_espeak('une caresse qui produit' => 'ynkaʁɛskipʁodyi')
      line = 'une caresse qui produit'
      sans_cache = described_class.scander_ligne(line, mute_e_words: ['caresse'])
      avec_cache = described_class.scander_ligne(line, mute_e_words: ['caresse'], cache: {})
      expect(sans_cache.syllabes).to eq(avec_cache.syllabes)
      expect(sans_cache.syllabes).to eq(described_class.scander_ligne(line).syllabes + 1)
    end

    it 'traiter_lignes en :auto détecte le régime avec les rimes, comme detecter_mode' do
      stub_espeak('la belle table ronde' => 'labɛltablʁɔ̃d')
      expect(Scansion::Classique).to receive(:detecter_mode)
        .with(anything, hash_including(:keys)).and_call_original
      described_class.traiter_lignes(['la belle table ronde'] * 3)
    end
  end

  describe 'alignement : lignes que l’aligneur ne savait pas suivre' do
    CAS_ALIGNES.each do |vers, ipa, attendu|
      it "aligne « #{vers} »" do
        stub_espeak(vers => ipa)
        r = plain(vers)
        expect(r.aligne).to be true
        expect(r.phones).to eq(attendu)
      end
    end

    it 'garde muet le e interne de vengeance en mode classique (e final compté)' do
      stub_espeak('la vengeance au fourreau' => 'lavɑ̃ʒɑ̃sofuʁo')
      r = process('la vengeance au fourreau', mode: :classique)
      expect(r.aligne).to be true
      expect(r.phones).to eq('la-vɑ̃-ʒɑ̃s-o-fu-ʁo')
    end
  end

  describe 'règle 1.2 b (contemporain) : e caduc et diérèse u (Scansion::ECaduc)' do
    def scan(line, raw)
      allow(described_class).to receive(:espeak).and_return(raw)
      described_class.traiter_ligne(line, mode: :contemporain)
    end

    it 'compte le e devant 3 consonnes ou une consonne géminée' do
      expect(scan('la table ronde', 'latablʁɔ̃d').phones).to eq('la-ta-blə-ʁɔ̃d')
      expect(scan('dans la vasque du père', 'dɑ̃lavaskdypɛʁ').phones).to eq('dɑ̃-la-vas-kə-dy-pɛʁ')
      expect(scan('telle la rose', 'tɛllaʁoz').phones).to eq('tɛ-lə-la-ʁoz')
    end

    it 'avec 2 consonnes : compté, sauf dans un mot en -re singulier' do
      expect(scan('mes pères criaient dessous mes pieds', 'mepɛʁkʁiɛdəsumepje').syllabes).to eq(9)
      expect(scan('mon père dormait dessous mes pieds', 'mɔ̃pɛʁdɔʁmɛdəsumepje').syllabes).to eq(8)
    end

    it 'avec 2 consonnes : pas compté dans un nombre en -e (NOMBRES_E) ; compté devant 3' do
      expect(scan('cinquante pour cent', 'sɛ̃kɑ̃tpuʁsɑ̃').phones).to eq('sɛ̃-kɑ̃t-puʁ-sɑ̃')
      expect(scan('il a trente jours devant lui', 'ilatʁɑ̃tʒuʁdəvɑ̃lyi').phones).to eq('il-a-tʁɑ̃t-ʒuʁ-də-vɑ̃-lyi')
      expect(scan('trente-trois ans', 'tʁɑ̃ttʁwazɑ̃').phones).to eq('tʁɑ̃-tə-tʁwa-zɑ̃')
    end

    it 'compte le e du pluriel devant voyelle, avec la liaison ; jamais devant une pause' do
      expect(scan('on est tubes avant tout', 'ɔ̃nɛtybzavɑ̃tu').phones).to eq('ɔ̃-nɛ-ty-bə-za-vɑ̃-tu')
      expect(scan('noires, mornes et criantes', 'nwaʁmɔʁnzekʁiɑ̃t').phones).to eq('nwaʁ-mɔʁ-nə-ze-kʁi-ɑ̃t')
    end

    it 'un tiret (–, —, ou - entre espaces) est une pause : le e qui le précède ne compte pas' do
      expect(scan('celle qui hurle – facile', 'sɛlkiyʁlfasil').phones).to eq('sɛ-lə-ki-yʁl-fa-sil')
      expect(scan('celle qui hurle - facile', 'sɛlkiyʁlfasil').phones).to eq('sɛ-lə-ki-yʁl-fa-sil')
    end

    it 'diérèse du « u » + a/e interne, pas des diérèses classiques' do
      expect(scan('une danse perpétuelle', 'yndɑ̃spɛʁpetyɛl').phones).to eq('y-nə-dɑ̃-sə-pɛʁ-pe-ty-ɛl')
      expect(scan('un emplâtre puant', 'œ̃nɑ̃platʁpyɑ̃').phones).to eq('œ̃-nɑ̃-pla-tʁə-py-ɑ̃')
      expect(scan('les nuées', 'lenye').phones).to eq('le-nye')
    end

    it 'la diérèse du « u » ne scinde pas le « i » du même mot (situation -> si-ty-a-sjɔ̃)' do
      expect(scan('la situation', 'lasitɥasjɔ̃').phones).to eq('la-si-ty-a-sjɔ̃')
      expect(scan('la ponctuation', 'lapɔ̃ktɥasjɔ̃').phones).to eq('la-pɔ̃k-ty-a-sjɔ̃')
    end

    it 'diérèse du « ou » + e/é/è (jouer, voué, alouettes), + i après consonne et liquide seulement' do
      expect(scan('de jouer', 'dəʒwe').phones).to eq('də-ʒu-e')
      expect(scan('mais voué', 'mɛvwe').phones).to eq('mɛ-vu-e')
      expect(scan('les alouettes lestes', 'lezalwɛtlɛst').phones).to eq('le-za-lu-ɛ-tə-lɛst')
      expect(scan('l’éblouissement', 'leblwismɑ̃').phones).to eq('le-blu-is-mɑ̃') # -ement : e interne muet
      expect(scan('je jouis', 'ʒəʒwi').phones).to eq('ʒə-ʒwi')
    end

    it 'pas de diérèse du « ou » devant un e muet, devant a, ni en tête de mot' do
      expect(scan('on louerait', 'ɔ̃lwəʁɛ').syllabes).to eq(3)
      expect(scan('ta couardise', 'takwaʁdiz').phones).to eq('ta-kwaʁ-diz')
      expect(scan('à l’ouest', 'alwɛst').phones).to eq('a-lwɛst')
    end
  end

  describe 'e interne après une voyelle : muet dans les deux modes' do
    it 'ne compte pas le e de dévouement, crierai, paiement, louerait, dénuement' do
      stub_espeak('le dévouement' => 'lədevumɑ̃', 'je crierai' => 'ʒəkʁiʁe', 'son paiement' => 'sɔ̃pɛmɑ̃',
                  'on louerait' => 'ɔ̃lwʁɛ', 'le dénuement' => 'lədenyəmɑ̃')
      expect(described_class.traiter_ligne('le dévouement', mode: :classique).phones).to eq('lə-de-vu-mɑ̃')
      expect(described_class.traiter_ligne('je crierai', mode: :classique).phones).to eq('ʒə-kʁi-ʁe')
      expect(described_class.traiter_ligne('son paiement', mode: :contemporain).phones).to eq('sɔ̃-pɛ-mɑ̃')
      expect(described_class.traiter_ligne('on louerait', mode: :contemporain).phones).to eq('ɔ̃-lu-ʁɛ')
      expect(described_class.traiter_ligne('le dénuement', mode: :contemporain).phones).to eq('lə-de-ny-mɑ̃')
    end

    it 'contemporain soutenu : le e interne des -ement tombe après voyelle + consonne ; classique le garde' do
      stub_espeak('il sait seulement' => 'ilsɛsølmɑ̃', 'les battements' => 'lebatmɑ̃',
                  'il sait justement' => 'ilsɛʒystəmɑ̃', 'il dit mêmement' => 'ildimɛmmɑ̃')
      contemporain = ->(l) { described_class.traiter_ligne(l, mode: :contemporain).phones }
      expect(contemporain.call('il sait seulement')).to eq('il-sɛ-søl-mɑ̃')
      expect(contemporain.call('les battements')).to eq('le-bat-mɑ̃')
      expect(contemporain.call('il sait justement')).to eq('il-sɛ-ʒys-tə-mɑ̃') # deux consonnes avant
      expect(contemporain.call('il dit mêmement')).to eq('il-di-mɛ-mə-mɑ̃') # géminée
      expect(described_class.traiter_ligne('il sait seulement', mode: :classique).phones).to eq('il-sɛ-sø-lə-mɑ̃')
    end

    it 'garde le e de -er, -et (appuyer, jouet) et le e après gu/qu (fatiguera)' do
      stub_espeak('pour appuyer' => 'puʁapyije', 'la fatiguera' => 'lafatigʁa')
      expect(described_class.traiter_ligne('pour appuyer', mode: :classique).syllabes).to eq(4)
      expect(described_class.traiter_ligne('la fatiguera', mode: :classique).phones).to eq('la-fa-ti-gə-ʁa')
    end
  end

  describe 'préfixe in- devant la même consonne : la consonne double se dit double (règle 5)' do
    it 'ferme la première syllabe et ouvre la suivante, sans syllabe de plus' do
      stub_espeak("l'illusion de participer" => 'lilyzjɔ̃dəpaʁtisipe',
                  "l'immense" => 'limɑ̃s',
                  "d'innombrables" => 'dinɔ̃bʁabl',
                  "l'irrationalité" => 'liʁasjonalite',
                  'Illusions' => 'ilyzjɔ̃')
      lire = ->(l) { described_class.traiter_ligne(l, mode: :contemporain) }
      expect(lire.call("l'illusion de participer").phones).to eq('lil-ly-zjɔ̃-də-paʁ-ti-si-pe')
      expect(lire.call("l'illusion de participer").syllabes).to eq(8)
      expect(lire.call("l'immense").phones).to eq('lim-mɑ̃s')
      expect(lire.call("d'innombrables").phones).to eq('din-nɔ̃-bʁabl')
      expect(lire.call("l'irrationalité").phones).to eq('liʁ-ʁa-sjo-na-li-te')
      expect(lire.call('Illusions').phones).to eq('il-ly-zjɔ̃')
    end

    it 'donne à chaque phone de la géminée sa lettre' do
      stub_espeak('illusion' => 'ilyzjɔ̃')
      r = described_class.traiter_ligne('illusion', mode: :contemporain)
      lettres = r.graphies.flatten.map { |g| [g.phones, g.char_debut] }
      expect(lettres.first(3)).to eq([['i', 0], ['l', 1], ['l', 2]])
    end

    it 'ne change rien hors du préfixe ni devant une voyelle nasale' do
      stub_espeak('immangeable' => 'ɛ̃mɑ̃ʒabl', 'la collection' => 'lakɔlɛksjɔ̃', 'nommer' => 'nɔme')
      lire = ->(l) { described_class.traiter_ligne(l, mode: :contemporain).phones }
      expect(lire.call('immangeable')).to eq('ɛ̃-mɑ̃-ʒabl')
      expect(lire.call('la collection')).to eq('la-kɔ-lɛk-sjɔ̃')
      expect(lire.call('nommer')).to eq('nɔ-me')
    end
  end

  describe '« ou » devant -e/-es/-ent muet rendu par un glide seul' do
    it 'ils jouent : le « ou » est la voyelle u (espeak : ilʒw)' do
      stub_espeak('ils jouent' => 'ilʒw', 'ils jouent dans' => 'ilʒwdɑ̃')
      expect(described_class.traiter_ligne('ils jouent', mode: :contemporain).phones).to eq('il-ʒu')
      expect(described_class.traiter_ligne('ils jouent dans', mode: :classique).phones).to eq('il-ʒu-dɑ̃')
    end
  end

  describe 'lot 3 : il y a, hiatus du clitique écrit, t euphonique, neuf ans' do
    def scan(line, raw, mode)
      allow(described_class).to receive(:espeak).and_return(raw)
      described_class.traiter_ligne(line, mode: mode).phones
    end

    it 'contemporain : le pronom « y » devant voyelle est le glide j ; classique : voyelle' do
      expect(scan('il y a des nuits', 'iliadenɥi', :contemporain)).to eq('il-ja-de-nɥi')
      expect(scan('il y a des nuits', 'iliadenɥi', :classique)).to eq('il-i-a-de-nɥi')
      expect(scan('Tant y a qu’il', 'tɑ̃tiakil', :contemporain)).to eq('tɑ̃-tja-kil')
    end

    it 'contemporain : un clitique écrit en entier devant voyelle fait hiatus, sauf postposé' do
      expect(scan('ce à quoi', 'səakwa', :contemporain)).to eq('sə-a-kwa')
      expect(scan('prends-le avec toi', 'pʁɑ̃ləavɛktwa', :contemporain)).to eq('pʁɑ̃-lə-a-vɛk-twa')
      expect(scan('dis-je à mon tour', 'diʒamɔ̃tuʁ', :contemporain)).to eq('di-ʒa-mɔ̃-tuʁ')
      expect(scan('ce à quoi', 'səakwa', :classique)).to eq('sa-kwa')
    end

    it 'garde le e d’un -te devant le t euphonique' do
      expect(scan('existe-t-il', 'ɛgzisttil', :contemporain)).to eq('ɛg-zis-tə-til')
      expect(scan('aime-t-il', 'ɛmtil', :contemporain)).to eq('ɛm-til')
    end

    it 'lit les nombres d’un vers en lettres (neuf ans : liaison en v)' do
      expect(scan('quand j’avais 9 ans', 'kɑ̃ʒavɛnœvɑ̃', :contemporain)).to eq('kɑ̃-ʒa-vɛ-nœ-vɑ̃')
    end
  end

  describe 'liaison en t après un mot en -ant (règle 1.13)' do
    def scan(line, raw, mode: :contemporain, registre: :soutenu)
      allow(described_class).to receive(:espeak).and_return(raw)
      described_class.traiter_ligne(line, mode: mode, registre: registre).phones
    end

    it 'lie le participe et l’adjectif devant une voyelle' do
      expect(scan('ayant étudié', 'ɛjɑ̃etydje')).to eq('ɛ-jɑ̃-te-ty-dje')
      expect(scan('éblouissant et frêle', 'ebluisɑ̃efʁɛl')).to eq('e-blu-i-sɑ̃-te-fʁɛl')
      expect(scan('ayant aimé', 'ɛjɑ̃ɛme', mode: :classique)).to eq('ɛ-jɑ̃-tɛ-me')
    end

    it 'ne lie ni devant une pause, ni en registre parlé' do
      expect(scan('marrant, avec', 'maʁɑ̃avɛk')).to eq('ma-ʁɑ̃-a-vɛk')
      expect(scan('ayant étudié', 'ɛjɑ̃etydje', registre: :parle)).to eq('ɛ-jɑ̃-e-ty-dje')
    end

    it 'ne lie pas le nom, reconnu à son déterminant' do
      expect(scan('un enfant à nourrir', 'œ̃nɑ̃fɑ̃anuʁiʁ')).to eq('œ̃-nɑ̃-fɑ̃-a-nu-ʁiʁ')
      expect(scan('le perdant est là', 'ləpɛʁdɑ̃ɛla')).to eq('lə-pɛʁ-dɑ̃-ɛ-la')
    end

    it 'après « en », le ou l’ est un pronom : le participe se lie' do
      expect(scan('en le voyant arriver', 'ɑ̃ləvwajɑ̃aʁive')).to eq('ɑ̃-lə-vwa-jɑ̃-ta-ʁi-ve')
    end

    it 'laisse les adverbes et prépositions en -ant à la lecture d’espeak-ng' do
      expect(scan('maintenant il pose', 'mɛ̃tnɑ̃ilpoz')).to eq('mɛ̃-tə-nɑ̃-il-poz')
      expect(scan('tant aimé', 'tɑ̃tɛme')).to eq('tɑ̃-tɛ-me')
    end
  end

  describe 'liaison d’un vers au suivant (règle 1.13)' do
    # +vers+ => IPA d'espeak (stub) ; rend les lectures du poème
    def lire(poeme, mode: :contemporain, registre: :soutenu)
      allow(described_class).to receive(:espeak) { |l| poeme.fetch(l, '') }
      described_class.traiter_lignes(poeme.keys, mode: mode, registre: registre).map(&:phones)
    end

    it 'ouvre le vers par la consonne finale du précédent devant à, au, aux, en' do
      poeme = { 'pour nous qui sommes exceptionnels' => 'puʁnukisɔmɛksɛpsjɔnɛl', 'à leurs yeux' => 'alœʁzjø' }
      expect(lire(poeme).last).to eq('za-lœʁ-zjø')
      expect(lire({ 'je vais chez' => 'ʒəvɛʃe', 'en ville' => 'ɑ̃vil' }).last).to eq('zɑ̃-vil')
    end

    it 'garde le compte de syllabes et porte la consonne sur la première lettre du vers' do
      poeme = { 'des jours entiers' => 'deʒuʁɑ̃tje', 'au soleil' => 'osɔlɛj' }
      allow(described_class).to receive(:espeak) { |l| poeme.fetch(l, '') }
      r = described_class.traiter_lignes(poeme.keys, mode: :contemporain).last
      expect(r.syllabes).to eq(3)
      expect(r.graphies.first.map { |g| [g.phones, g.char_debut, g.char_fin] }).to eq([['z', 0, 1], ['o', 0, 1]])
    end

    it 'traverse une ligne vide, pas une ponctuation' do
      expect(lire({ 'les jours entiers' => 'leʒuʁɑ̃tje', '' => '', 'à la mer' => 'alamɛʁ' }).last).to eq('za-la-mɛʁ')
      expect(lire({ 'dans les recoins,' => 'dɑ̃leʁəkwɛ̃', 'en quête' => 'ɑ̃kɛt' }).last).to eq('ɑ̃-kɛt')
    end

    it 'ne lie ni après un pluriel en -es, ni après une consonne déjà dite, ni devant un autre mot' do
      expect(lire({ 'les étoiles' => 'lezetwal', 'à midi' => 'amidi' }).last).to eq('a-mi-di')
      expect(lire({ 'un os' => 'œ̃nɔs', 'à ronger' => 'aʁɔ̃ʒe' }).last).to eq('a-ʁɔ̃-ʒe')
      expect(lire({ 'des caresses appuyées' => 'dekaʁɛsapɥije', 'à midi' => 'amidi' }).last).to eq('a-mi-di')
      expect(lire({ 'les jours entiers' => 'leʒuʁɑ̃tje', 'et la mer' => 'elamɛʁ' }).last).to eq('e-la-mɛʁ')
    end

    it 'vaut en vers classique, pas en registre parlé' do
      poeme = { 'des jours entiers' => 'deʒuʁɑ̃tje', 'au soleil' => 'osɔlɛj' }
      expect(lire(poeme, mode: :classique).last).to eq('zo-sɔ-lɛj')
      expect(lire(poeme, registre: :parle).last).to eq('o-sɔ-lɛj')
    end

    it 'passe par la couche accents, après le tirage 3.2' do
      poeme = { 'des jours entiers' => 'deʒuʁɑ̃tje', 'au soleil' => 'osɔlɛj' }
      allow(described_class).to receive(:espeak) { |l| poeme.fetch(l, '') }
      a = Scansion::Accents.analyser_lignes(poeme.keys, mode: :contemporain)
      expect(a.last.syllabes.first).to start_with('z')
    end
  end

  describe 'r final restauré devant une voyelle (règle 1.13)' do
    def scan(line, raw, mode = :contemporain)
      allow(described_class).to receive(:espeak).and_return(raw)
      described_class.traiter_ligne(line, mode: mode).phones
    end

    it 'le rend à l’infinitif, pronom objet compris' do
      expect(scan('aller à la chasse', 'alealaʃas')).to eq('a-leʁ-a-la-ʃas')
      expect(scan('pour le quitter enfin', 'puʁləkiteɑ̃fɛ̃')).to eq('puʁ-lə-ki-teʁ-ɑ̃-fɛ̃')
      expect(scan('aimer encore', 'ɛmeɑ̃kɔʁ', :classique)).to eq('ɛ-meʁ-ɑ̃-kɔʁ')
    end

    it 'l’ôte devant une pause graphique' do
      expect(scan('travailler, alors', 'tʁavajealɔʁ')).to eq('tʁa-va-je-a-lɔʁ')
      expect(scan('aimer ; elle', 'ɛmeɛl', :classique)).to eq('ɛ-me-ɛl')
    end

    it 'l’ôte après un déterminant qui n’est jamais pronom : le mot est un nom' do
      expect(scan('un cerisier en fleur', 'œ̃səʁizjeɑ̃flœʁ')).to eq('œ̃-sə-ʁi-zje-ɑ̃-flœʁ')
      expect(scan('son passager allait', 'sɔ̃pasaʒealɛ')).to eq('sɔ̃-pa-sa-ʒe-a-lɛ')
    end

    it 'aligne la liaison en t après « -ouait » (la finale n’est pas avalée)' do
      allow(described_class).to receive(:espeak).and_return('ilʒwɛtœ̃nɛʁ')
      r = described_class.traiter_ligne('il jouait un air', mode: :contemporain)
      expect(r.aligne).to be true
      expect(r.phones).to eq('il-ʒwɛ-tœ̃-nɛʁ')
      expect(scan('avouait-il', 'avwɛtil')).to eq('a-vwɛ-til')
    end

    it 'garde celui d’un adjectif placé avant le nom, après un déterminant' do
      expect(scan('un léger ennui', 'œ̃leʒeɑ̃nyi')).to eq('œ̃-le-ʒeʁ-ɑ̃-nyi')
      expect(scan('un singulier effet', 'œ̃sɛ̃gyljeefɛ')).to eq('œ̃-sɛ̃-gy-ljeʁ-e-fɛ')
      expect(scan('un entier abandon', 'œ̃nɑ̃tjeabɑ̃dɔ̃')).to eq('œ̃-nɑ̃-tjeʁ-a-bɑ̃-dɔ̃')
    end
  end

  describe 'entrée d’espeak-ng' do
    it 'masque balises et entités, lit les nombres en lettres, en gardant les positions' do
      ligne = '<ins>Note</ins> du 16è, 1er &amp; 2nde'
      expect(described_class.normaliser_entree(ligne).split).to eq(%w[Note du seizième , premier seconde])
      expect(described_class.masque(ligne).length).to eq(ligne.length)
      expect(described_class.masque(ligne).index('Note')).to eq(5)
    end

    it 'lit un nombre en lettres seulement dans un vers, pas dans une date ni un numéro' do
      n = Scansion::Nombres
      expect(%w[1 16 21 30 71 80 81 91 200 2025].map { |x| n.en_lettres(x.to_i) })
        .to eq(['un', 'seize', 'vingt et un', 'trente', 'soixante et onze', 'quatre-vingts', 'quatre-vingt-un',
                'quatre-vingt-onze', 'deux cents', 'deux mille vingt-cinq'])
      expect([[1, 'er'], [1, 're'], [2, 'nde'], [17, 'è'], [5, 'ème'], [9, 'e'], [21, 'e']].map do |x, s|
        n.en_lettres(x, s)
      end)
        .to eq(%w[premier première seconde dix-septième cinquième neuvième] + ['vingt et unième'])
      expect(n.occurrences('ceux du 17è, situés')).to eq([[8, 10, 'dix-septième']])
      expect(n.occurrences('_13/11/2008_')).to eq([])
      expect(n.occurrences('## 1.')).to eq([])
      expect(n.occurrences('soit 13/11 oeufs')).to eq([])
    end

    it 'lit les milliers groupés, les décimaux et les heures, en masquant tout leur empan' do
      n = Scansion::Nombres
      expect(n.occurrences('600 000 habitants')).to eq([[0, 6, 'six cent mille']])
      expect(n.occurrences("de 10\u202F000 pas")).to eq([[3, 8, 'dix mille']])
      expect(n.occurrences('soit 1,66 oeuf, 1,05 m'))
        .to eq([[5, 8, 'un virgule soixante-six'], [16, 19, 'un virgule zéro cinq']])
      expect(n.occurrences('vers 1h23, puis 5h et 21h01'))
        .to eq([[5, 8, 'une heure vingt-trois'], [16, 17, 'cinq heures'], [22, 26, 'vingt et une heures une']])
      expect(n.occurrences('1,2,3 partez')).to eq([])
      expect(n.occurrences('vers 00h86 et 25h')).to eq([])
      expect(%w[80000 200000 1000000 2300000 3000000000].map { |x| n.cardinal(x.to_i) })
        .to eq(['quatre-vingt mille', 'deux cent mille', 'un million', 'deux millions trois cent mille',
                'trois milliards'])
      ligne = 'c’est 1h23 et 1,5 cm'
      expect(described_class.masque(ligne)).to eq('c’est      et     cm')
      expect(described_class.normaliser_entree(ligne).split)
        .to eq(%w[c’est une heure vingt-trois et un virgule cinq cm])
    end

    it 'lit le signe % « pour cent », après un nombre ou seul, pas dans une adresse (%20)' do
      n = Scansion::Nombres
      expect(n.occurrences('une baisse de 50 %')).to eq([[14, 17, 'cinquante pour cent']])
      expect(n.occurrences('à 100% sûr')).to eq([[2, 5, 'cent pour cent']])
      expect(n.occurrences('un taux de 2,5 % par an')).to eq([[11, 15, 'deux virgule cinq pour cent']])
      expect(n.occurrences('cent % des gens')).to eq([[5, 5, 'pour cent']])
      expect(n.occurrences('lien%20ici avec')).to eq([])
      expect(described_class.masque('à 100% sûr')).to eq('à      sûr')
      expect(described_class.normaliser_entree('cent % des gens').split).to eq(%w[cent pour cent des gens])
    end

    it 'lit tout nombre en lecture :tous (poème de l’auteur), seulement le sûr en lecture prudente' do
      n = Scansion::Nombres
      lignes = ['j’en ai 40,', 'il a fait 5000 pas', 'le 3 janvier 1852', 'à 0 heure', '1914']
      prudente = lignes.map { |l| n.occurrences(l).map(&:last) }
      tous = described_class.avec_nombres(:tous) { lignes.map { |l| n.occurrences(l).map(&:last) } }
      expect(prudente).to eq([[], [], [], [], []])
      expect(tous).to eq([['quarante'], ['cinq mille'], ['trois', 'mille huit cent cinquante-deux'], ['zéro'],
                          ['mille neuf cent quatorze']])
      # restent muets dans les deux : titre markdown, numéro de section, date en chiffres
      described_class.avec_nombres(:tous) do
        expect(['## Uniformes 1', '2. Titre', '_13/11/2008_'].map { |l| n.occurrences(l) }).to eq([[], [], []])
      end
      expect(n.lecture).to eq(:prudente)
      expect { described_class.avec_nombres(:toutes) { nil } }.to raise_error(ArgumentError)
    end

    it 'fait d’une ligne en chiffres romains un titre sans mot' do
      expect(described_class.titre_romain?('&nbsp;&nbsp;IV.')).to be true
      expect(described_class.normaliser_entree('  II')).to eq(' ')
      expect(described_class.titre_romain?('Il vit')).to be false
    end

    it 'réécrit le t euphonique, le qu’ familier et -écus pour espeak seulement' do
      expect(described_class.entree_espeak('Qu’a-t-il fait')).to eq('Qu’a til fait')
      expect(described_class.entree_espeak('Pas qu’l’argent')).to eq('Pas qu’ l’argent')
      expect(described_class.entree_espeak('qu’il')).to eq('qu’il')
      expect(described_class.entree_espeak('je vécus, survécus, des écus, le blocus'))
        .to eq('je vécues, survécues, des écues, le blocus')
    end

    it 'écrit ô le premier o des noms bibliques en hiatus, pas celui de road' do
      expect(described_class.entree_espeak('De Joad, de Moab ; BOAZ et Booz'))
        .to eq('De Jôad, de Môab ; BÔAZ et Bôoz')
      expect(described_class.entree_espeak('on the road, load')).to eq('on the road, load')
    end

    it 'écrit Aron pour Aaron (deux syllabes), pas pour Aaronson' do
      expect(described_class.entree_espeak('d’Aaron, AARON, Aaronson')).to eq('d’Aron, ARON, Aaronson')
    end

    it 'écrit z le « sh » des composés lus s + h muet (gentilshommes, Malesherbes, transhumance)' do
      expect(described_class.entree_espeak('GENTILSHOMMES, Malesherbe, la transhumance, un shako'))
        .to eq('GENTIZOMMES, Malezerbe, la tranzumance, un shako')
    end

    it 'aligne gentilshommes lu ʒɑ̃tizɔm (l muet, s lu z, h muet)' do
      allow(described_class).to receive(:espeak_brut).with('les gentizommes').and_return('le ʒɑ̃tizɔm')
      expect(described_class.scander_ligne('les gentilshommes'))
        .to have_attributes(aligne: true, phones: 'le-ʒɑ̃-ti-zɔm')
    end

    it 'aligne le ŋ des emprunts en -ing et rend le r non dit (parking, camping), la virgule tient' do
      allow(described_class).to receive(:espeak_brut).with('le parking, à').and_return('lə (en)pɑːkɪŋ(fr), a')
      allow(described_class).to receive(:espeak_brut).with('le camping').and_return('lə kampiŋ')
      allow(described_class).to receive(:espeak_brut).with('les premiers échecs').and_return('le pʁəmje zeʃɛk')
      expect(described_class.scander_ligne('le parking, à')).to have_attributes(aligne: true, phones: 'lə-pɑʁ-kiŋ-a')
      expect(described_class.scander_ligne('le camping')).to have_attributes(aligne: true, phones: 'lə-kam-piŋ')
      expect(described_class.scander_ligne('les premiers échecs').phones).to eq('le-pʁə-mje-ze-ʃɛk')
    end

    it 'aligne « sh » sur ʃ (Ashod), garde s + h muet ailleurs (déshabiller)' do
      allow(described_class).to receive(:espeak_brut).with('et Ashod').and_return('e aʃɔd')
      allow(described_class).to receive(:espeak_brut).with('déshabiller').and_return('dezabije')
      expect(described_class.scander_ligne('et Ashod')).to have_attributes(aligne: true, phones: 'e-a-ʃɔd')
      expect(described_class.scander_ligne('déshabiller')).to have_attributes(aligne: true, phones: 'de-za-bi-je')
    end

    it 'lit « vécus » sans s (réécriture -écues), avec liaison devant voyelle' do
      allow(described_class).to receive(:espeak_brut).with('je vécues').and_return('ʒə veky')
      allow(described_class).to receive(:espeak_brut)
        .with('nous avons vécues ensemble').and_return('nuz avɔ̃ vekyz ɑ̃sɑ̃bl')
      expect(described_class.scander_ligne('je vécus').phones).to eq('ʒə-ve-ky')
      expect(described_class.scander_ligne('nous avons vécus ensemble').phones).to eq('nu-za-vɔ̃-ve-ky-zɑ̃-sɑ̃bl')
    end

    it 'réécrit -sied(s) en -sié(s) pour espeak (sied, assied, assieds-toi)' do
      expect(described_class.entree_espeak('Il te sied bien, il s’assied, assieds-toi'))
        .to eq('Il te sié bien, il s’assié, assiés-toi')
      expect(described_class.entree_espeak('un siège, le pied')).to eq('un siège, le pied')
    end

    it 'lit le trait d’union devant une voyelle ou un h comme une espace, pour la liaison' do
      expect(described_class.entree_espeak('Peut-être, c’est-à-dire')).to eq('Peut être, c’est à-dire')
      expect(described_class.entree_espeak('les États-Unis, fais-en, là-haut'))
        .to eq('les États Unis, fais en, là haut')
      expect(described_class.entree_espeak('est-ce, dis-je, rez-de-chaussée')).to eq('est-ce, dis-je, rez-de-chaussée')
      expect(described_class.entree_espeak('un mot - encore')).to eq('un mot - encore')
    end

    it 'ne fait passer la liaison qu’après un mot liant quand le premier mot finit en -s, -x ou -z' do
      expect(described_class.entree_espeak('des porcs-épics, des guets-apens, des orangs-outangs'))
        .to eq('des porcs-épics, des guets-apens, des orangs-outangs')
      expect(described_class.entree_espeak('quelques-uns, sous-entendu, très-humble, trois-étoiles'))
        .to eq('quelques uns, sous entendu, très humble, trois étoiles')
      expect(described_class.entree_espeak('le Bas-Empire, le tiers-état, chez-elle'))
        .to eq('le Bas Empire, le tiers état, chez elle')
      expect(described_class.entree_espeak('nez-à-nez, dos-à-dos, deux-à-deux'))
        .to eq('nez-à-nez, dos-à-dos, deux à deux')
    end

    it 'lie un couple libre de deux noms quand le premier finit en -es' do
      expect(described_class.entree_espeak('ces poètes-éditeurs, les hommes-oiseaux'))
        .to eq('ces poètes éditeurs, les hommes oiseaux')
      expect(described_class.entree_espeak('Poètes-éditeurs')).to eq('Poètes éditeurs')
      expect(described_class.entree_espeak('les bêtes-à-corne, Georges-Emmanuel'))
        .to eq('les bêtes-à-corne, Georges-Emmanuel')
    end

    it 'garde le trait d’union après un nom pluriel devant à, au, aux, en, et dans un prénom double' do
      expect(described_class.entree_espeak('des arcs-en-ciel, les bêtes-à-corne'))
        .to eq('des arcs-en-ciel, les bêtes-à-corne')
      expect(described_class.entree_espeak('un arc-en-ciel')).to eq('un arc en-ciel')
      expect(described_class.entree_espeak('Jules-Antoine et François-Emmanuel'))
        .to eq('Jules-Antoine et François-Emmanuel')
      expect(described_class.entree_espeak('les États-Unis, les Beaux-Arts')).to eq('les États Unis, les Beaux Arts')
      expect(described_class.entree_espeak('Fais-en, allez-vous-en')).to eq('Fais en, allez-vous en')
    end

    it 'lit d’un tenant le mot répété autour de « à » ou « en »' do
      expect(described_class.entree_espeak('vis-à-vis, pas-à-pas')).to eq('vis à vis, pas à pas')
    end

    it 'écrit « amer » avec son r pour espeak seulement' do
      expect(described_class.entree_espeak('un goût amer, AMER, des fruits amers'))
        .to eq('un goût amère, AMÈRE, des fruits amères')
      expect(described_class.entree_espeak('l’amertume, ramer')).to eq('l’amertume, ramer')
    end

    it 'écrit « tou » pour « tous » devant deux, trois, quatre, ceux et les noms de locutions' do
      expect(described_class.entree_espeak('Tous deux, tous quatre, TOUS ceux-là, de tous côtés'))
        .to eq('Tou deux, tou quatre, TOU ceux-là, de tou côtés')
    end

    it 'écrit « toux » pour « tous » devant autres (liaison en z)' do
      expect(described_class.entree_espeak('à tous autres plaisirs')).to eq('à toux autres plaisirs')
      expect(described_class.entree_espeak('tous les autres')).to eq('tous les autres')
    end

    it 'laisse « tous » pronom, ou séparé de la suite par une ponctuation' do
      ['offert à tous', 'soyons tous frères', 'tous vers le ciel', 'pour tous, deux mots',
       'tous les deux'].each do |vers|
        expect(described_class.entree_espeak(vers)).to eq(vers)
      end
    end

    it 'sépare « de » de « son » devant une voyelle ou un h, pour espeak seulement' do
      expect(described_class.entree_espeak('loin de son âme')).to eq('loin de, son âme')
      expect(described_class.entree_espeak('De son hypothétique existence')).to eq('De, son hypothétique existence')
      expect(described_class.entree_espeak('de son père, à son âme')).to eq('de son père, à son âme')
      expect(described_class.entree_espeak('un monde sonore')).to eq('un monde sonore')
    end

    it 'réécrit le pronom -y final (-zi après s, x, z) et le ï final pour espeak' do
      expect(described_class.entree_espeak('Songez-y, je'))
        .to eq('Songez-zi, je')
      expect(described_class.entree_espeak('Retournons-y. Vas-y')).to eq('Retournons-zi. Vas-zi')
      expect(described_class.entree_espeak('allez-y donc, y-a-t-il')).to eq('allez-zi donc, y a til')
      expect(described_class.entree_espeak('haï, haïe, Sinaï, zoïle')).to eq('hahi, hahie, Sinahi, zohile')
      expect(described_class.entree_espeak('naïf, Moïse, haïr, païen')).to eq('naïf, Moïse, haïr, païen')
    end

    it 'aligne les queues -cts et -pt, prononcées ou non (instincts, prompt, respect qui)' do
      stub_espeak('les instincts' => 'lezɛ̃stɛ̃', 'trop prompt pour' => 'tʁopʁɔ̃puʁ',
                  'le respect qui' => 'ləʁɛspɛktki', 'aux aspects charmants' => 'ozaspɛktʃaʁmɑ̃',
                  'il est stupide' => 'ilɛstypid')
      expect(plain('les instincts').phones).to eq('le-zɛ̃s-tɛ̃')
      expect(plain('trop prompt pour').phones).to eq('tʁo-pʁɔ̃-puʁ')
      expect(plain('le respect qui').phones).to eq('lə-ʁɛs-pɛkt-ki')
      expect(plain('aux aspects charmants').phones).to eq('o-zas-pɛkt-ʃaʁ-mɑ̃')
      expect(plain('il est stupide').phones).to eq('il-ɛ-sty-pid')
    end

    it 'aligne y entre voyelles : moyenne, voyions (deux glides), et la nasale devant un glide' do
      stub_espeak('la moyenne' => 'lamwajɛn', 'le moyen' => 'ləmwajɛ̃', 'nous voyions' => 'nuvwajjɔ̃',
                  'un rond noir' => 'œ̃ʁɔ̃nwaʁ')
      expect(plain('la moyenne').phones).to eq('la-mwa-jɛn')
      expect(plain('le moyen').phones).to eq('lə-mwa-jɛ̃')
      expect(plain('nous voyions').phones).to eq('nu-vwaj-jɔ̃')
      expect(plain('un rond noir').phones).to eq('œ̃-ʁɔ̃-nwaʁ')
    end

    it 'fluide, druide : « ui » en deux voyelles (fly-id), bruit et bruyant non' do
      stub_espeak('le fluide dort' => 'ləflyiddɔʁ', 'le bruyant dort' => 'ləbʁyijɑ̃dɔʁ')
      expect(plain('le fluide dort').phones).to eq('lə-fly-id-dɔʁ')
      expect(plain('le bruyant dort').phones).to eq('lə-bʁyi-jɑ̃-dɔʁ')
    end

    it 'aî, eû : un seul son, la voyelle du mot suivant reste au mot suivant' do
      stub_espeak('Il me plaît, et nous partons' => 'ilməplɛenupaʁtɔ̃',
                  'Ma main eût armé la tienne' => 'mamɛ̃yaʁmelatjɛn')
      expect(described_class.traiter_ligne('Il me plaît, et nous partons', mode: :contemporain))
        .to have_attributes(phones: 'il-mə-plɛ-e-nu-paʁ-tɔ̃', aligne: true, syllabes: 7)
      expect(described_class.traiter_ligne('Ma main eût armé la tienne', mode: :contemporain))
        .to have_attributes(phones: 'ma-mɛ̃-y-aʁ-me-la-tjɛn', aligne: true, syllabes: 7)
    end

    it 'lit « pays » en deux syllabes : le i après « ay » n’est pas un écho' do
      stub_espeak('le pays dort' => 'ləpɛidɔʁ')
      expect(described_class.traiter_ligne('le pays dort', mode: :contemporain).phones).to eq('lə-pɛ-i-dɔʁ')
    end

    it 'classique : un nom propre en -es élide son e devant voyelle si le vers atteint un mètre' do
      l = 'Mettons Jean-Jacques au bagne et Voltaire au chenil.'
      stub_espeak(l => 'mɛtɔ̃ʒɑ̃ʒakobaɲevɔltɛʁoʃənil')
      r = described_class.traiter_ligne(l, mode: :classique)
      expect(r).to have_attributes(aligne: true, syllabes: 12)
      expect(r.phones).to start_with('mɛ-tɔ̃-ʒɑ̃-ʒak-o')
      expect(described_class::Classique.candidats_elision(l)).to eq(['jacques'])
    end

    it 'relit sans « th » ni apostrophe devant h ou consonne un vers lu en partie à l’anglaise' do
      expect(described_class.relectures('jusqu’aujourd’hui, dans l’éther'))
        .to eq(['jusqu’aujourd’hui, dans l’étère', 'jusqu’aujourdhui, dans l’étère'])
      # « qu' » + h détaché (collé, « quhier » se lit kje) ; une élision devant
      # voyelle garde son apostrophe (« cest » se lirait sɛst)
      expect(described_class.relectures('c’est bien vous qu’hier')).to eq(['c’est bien vous qu’ hier'])
      expect(described_class.relectures('qu’il faut que les grand’mères'))
        .to eq(['qu’il faut que les grandmères'])
    end

    it 'voit une pause graphique précédée d’une espace (typographie française)' do
      words = %w[hélas il vient]
      expect(described_class.marques_pause('Hélas ! il vient', words)).to eq([true, false, false])
      expect(described_class.marques_pause('Hélas! il vient', words)).to eq([true, false, false])
      expect(described_class.marques_pause('Hélas il vient', words)).to eq([false, false, false])
    end

    it 'réécrit les « th » que espeak-ng lit à l’anglaise, et compte les bascules' do
      expect(described_class.reecrire_th('Mithridate, Judith, luths, éthers, Macbeth, Thé'))
        .to eq('Mitridate, Judite, lutes, étères, Macbète, Té')
      expect(described_class.changements_de_langue('(en)mɪθɹɪdeɪt(fr) ɛ la')).to eq(1)
      expect(described_class.changements_de_langue('la bɛl tabl')).to eq(0)
    end

    it 'relit le vers réécrit quand espeak-ng bascule en anglais' do
      allow(described_class).to receive(:espeak_brut).with('Mithridate est là').and_return('(en)mɪθɹɪdeɪt(fr) ɛ la')
      allow(described_class).to receive(:espeak_brut).with('Mitridate est là').and_return('mitʁidat ɛ la')
      expect(described_class.espeak('Mithridate est là')).to eq('mitʁidatɛla')
    end
  end

  describe 'lettres de style (italique ou gras simulés)' do
    it 'remplace les lettres « mathématiques » et pleine chasse par des lettres ordinaires, un caractère pour un' do
      styled = '𝘊’𝘦𝘴𝘵 𝐠𝐫𝐚𝐬 ｍｏｔ ℎ'
      plain = described_class.lettres_ordinaires(styled)
      expect(plain).to eq('C’est gras mot h')
      expect(plain.length).to eq(styled.length) # positions inchangées
    end

    it 'laisse les symboles sans lettre ordinaire d’un seul caractère (℃, №)' do
      expect(described_class.lettres_ordinaires('℃ №')).to eq('℃ №')
    end

    it 'lit les traits d’union typographiques (U+2010, U+2011 insécable) comme celui du clavier' do
      expect(described_class.lettres_ordinaires("dit\u2011il, peut\u2010être")).to eq('dit-il, peut-être')
      clavier = described_class.traiter_ligne('dit-il, peut-être, vas-y', mode: :contemporain)
      insecable = described_class.traiter_ligne("dit\u2011il, peut\u2011être, vas\u2010y", mode: :contemporain)
      expect(insecable.phones).to eq(clavier.phones)
      expect(insecable.aligne).to be(true)
      expect(insecable.etendues_mots).to eq(clavier.etendues_mots) # positions inchangées
    end

    it 'lit un accent tapé comme diacritique séparé (« e » + U+0302) comme la lettre accentuée' do
      decompose = described_class.traiter_ligne("C’est peut-e\u0302tre la me\u0302me chose", mode: :contemporain)
      compose = described_class.traiter_ligne('C’est peut-être la même chose', mode: :contemporain)
      expect(decompose.phones).to eq(compose.phones)
    end

    it 'garde les positions du texte d’origine quand un accent est séparé (masque, graphies)' do
      line = "la me\u0302me chose"
      expect(described_class.masque(line).length).to eq(line.length)
      a = Scansion::Accents.analyser_ligne(line, mode: :contemporain)
      mot = a.tokens.find { |t| t.surface == 'même' }
      expect(line[mot.char_debut..mot.char_fin]).to eq("me\u0302me")
      lues = a.graphies.flatten.select(&:char_debut).map { |g| [g.phones, line[g.char_debut..g.char_fin]] }
      expect(lues).to include(%w[ɛ ê], %w[m m])
    end

    it 'lit un vers en italique simulé comme le même vers en lettres ordinaires' do
      styled = described_class.traiter_ligne('𝘓𝘦 𝘷𝘦𝘯𝘵 𝘴𝘦 𝘭𝘰𝘯𝘨 𝘥𝘶 𝘣𝘰𝘪𝘴', mode: :contemporain)
      plain = described_class.traiter_ligne('Le vent se long du bois', mode: :contemporain)
      expect(styled.phones).to eq(plain.phones)
      expect(styled.repli?).to be(false)
    end
  end

  describe 'sujet inversé : liaison en t' do
    it 'restaure le t ou le d final devant il, elle, on' do
      expect(process('vient-il ce soir', mode: :contemporain).phones).to eq('vjɛ̃-til-sə-swaʁ')
      expect(process('que dit-elle encore', mode: :contemporain).phones).to start_with('kə-di-tɛl')
      expect(process('prend-on un verre', mode: :contemporain).phones).to start_with('pʁɑ̃-tɔ̃')
    end
    it '-ent reste muet devant la liaison' do
      expect(process('viennent-ils enfin', mode: :contemporain).phones).to start_with('vjɛn-til')
    end
    it 'pas de liaison en n après « on » inversé' do
      expect(process('devient-on éditeur', mode: :contemporain).phones).to eq('də-vjɛ̃-tɔ̃-e-di-tœʁ')
    end
  end

  describe '« ouï » : le tréma marque le hiatus' do
    it 'u et i en deux syllabes' do
      expect(process('un bruit inouï', mode: :contemporain).phones).to eq('œ̃-bʁyi-i-nu-i')
      expect(process('un chouïa', mode: :contemporain).phones).to eq('œ̃-ʃu-ja')
      expect(process('oui je viens', mode: :contemporain).phones).to eq('wi-ʒə-vjɛ̃')
    end
  end
end
