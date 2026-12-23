# frozen_string_literal: true

# Tests RSpec pour lib/scansion/accents.rb (Scansion::Accents).
#
# La couche espeak-ng (Scansion.espeak) est bouchonnée comme dans
# syllabification_spec.rb : la suite est déterministe et tourne sans espeak-ng.
# Les bouchons enregistrent ce que le vrai espeak-ng produit pour chaque
# ligne ; les résultats alignés portent des etendues_mots, donc le repli sur
# mot isolé (Phonemizer.phonemize) n'est jamais appelé ici.

require_relative '../lib/scansion/accents'

RSpec.describe Scansion::Accents do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  describe '.analyser_lignes (mode contemporain, mode: :contemporain)' do
    it '« les rois criaient dessous mes pieds » -> 8 syllabes ; frontière entre mots pleins (rois | criaient)' do
      stub_espeak('les rois criaient dessous mes pieds' => 'leʁwakʁiɛdəsumepje')
      a = described_class.analyser_lignes(['les rois criaient dessous mes pieds'],
                                          mode: :contemporain).first
      expect(a.syllabes.size).to eq(8)
      expect(a.accents).to eq([1, 3, 7]) # rois | criaient | (dessous) mes pieds
      expect(a.accents_mots).to eq([7]) # « criaient » (verbe fini) sans ˌ
      expect(a.notation).to eq('le-ˈʁwa |-kʁi-ˈɛ |-də-su-me-ˈpje')
    end

    # e fixe d'un monosyllabe en fin de vers : gardé et accentué (« de ce
    # que », « ni de ») ; postposé par un trait d'union, il tombe (sauf
    # « le ») ; devant des guillemets, le groupe n'est pas fini
    it 'un que / de / le final garde son e et porte l’accent, pas -je / -ce' do
      stub_espeak('de leurs choix, ni en général de ce que' => 'dəlœʁʃwaniɑ̃ʒeneʁaldəsəkə',
                  'mais enfin, cela se tente, serait-ce' => 'mɛzɑ̃fɛ̃səlasətɑ̃tsəʁɛsə',
                  'Saurais-je sans revoir celui-là,' => 'soʁɛʒəsɑ̃ʁəvwaʁsəlyila',
                  'dis-le' => 'dilə', 'que le «moi» existe' => 'kələmwaɛgzist')
      {
        'de leurs choix, ni en général de ce que' => 'də-lœʁ-ˈʃwa |-ni-ɑ̃-ʒe-ne-ˈʁal |-də-sə-ˈkə',
        'mais enfin, cela se tente, serait-ce' => 'mɛ-zɑ̃-ˈfɛ̃ |-sə-la-sə-ˈtɑ̃t |-sə-ˈʁɛs',
        'Saurais-je sans revoir celui-là,' => 'so-ˈʁɛ-ʒə |-sɑ̃-ʁə-ˈvwaʁ |-sə-lyi-ˈla',
        'dis-le' => 'di-ˈlə', 'que le «moi» existe' => 'ˈkə-lə |-ˈmwa |-ɛg-ˈzist'
      }.each do |vers, attendu|
        expect(described_class.analyser_lignes([vers], mode: :contemporain).first.notation).to eq(attendu), vers
      end
    end

    # « font » (une syllabe) rejoint son COD ; « d'ange » (une syllabe)
    # rejoint « sur ta peau » : groupes de sens 4/4
    it '« font un reflet sur ta peau d’ange » -> groupes 4/4 (groupes d’une syllabe fusionnés)' do
      stub_espeak('font un reflet sur ta peau d’ange' => 'fɔ̃tœ̃ʁəflɛsyʁtapodɑ̃ʒ')
      a = described_class.analyser_lignes(['font un reflet sur ta peau d’ange'],
                                          mode: :contemporain).first
      expect(a.syllabes.size).to eq(8)
      expect(a.accents).to eq([3, 7])
      expect(a.notation).to eq('fɔ̃-tœ̃-ʁə-ˈflɛ |-syʁ-ta-ˌpo-ˈdɑ̃ʒ')
    end

    it '« qui sans qu’amer aucun s’efface » -> seuls amer et efface sont accentués' do
      stub_espeak('qui sans qu’amer aucun s’efface' => 'kisɑ̃kameokœ̃sefas')
      a = described_class.analyser_lignes(['qui sans qu’amer aucun s’efface'],
                                          mode: :contemporain).first
      expect(a.accents).to eq([3, 7])
      expect(a.accents_mots).to eq([3, 7])
    end

    it 'un mot d’une syllabe rejoint son voisin (« de bile noire » : noire ne fait pas groupe seul)' do
      stub_espeak('de bile noire qui s’écoule' => 'dəbilnwaʁkisekul')
      a = described_class.analyser_lignes(['de bile noire qui s’écoule'], mode: :contemporain).first
      expect(a.notation).to eq('də-ˌbi-lə-ˈnwaʁ |-ki-se-ˈkul') # e de « bile » : 2 consonnes (1.2 b)
    end

    it 'frontière entre deux mots pleins en contemporain (« reflets | dérisoires »)' do
      stub_espeak('les reflets dérisoires' => 'ləʁəflɛdeʁizwaʁ')
      a = described_class.analyser_lignes(['les reflets dérisoires'], mode: :contemporain).first
      expect(a.notation).to include('ˈflɛ |-de')
    end

    it 'deux mots pleins restent ensemble en classique (« la belle table ronde »)' do
      stub_espeak('la belle table ronde' => 'labɛltablʁɔ̃d')
      a = described_class.analyser_ligne('la belle table ronde', mode: :classique)
      expect(a.accents).to eq([5])
    end

    it '« alors » ouvre un groupe, « alors que » est une locution (« cerveau | alors que rien »)' do
      stub_espeak('dans mon cerveau alors que rien' => 'dɑ̃mɔ̃sɛʁvoalɔʁkəʁjɛ̃')
      a = described_class.analyser_lignes(['dans mon cerveau alors que rien'], mode: :contemporain).first
      expect(a.notation).to eq('dɑ̃-mɔ̃-sɛʁ-ˈvo |-a-ˌlɔʁ-kə-ˈʁjɛ̃')
    end

    it 'mot plein suivi d’une préposition (hors de) : frontière en contemporain (« d’or | en ta chair »)' do
      stub_espeak('vide truffé d’or en ta chair absente' => 'vidə tʁyfe dɔʁ ɑ̃ ta ʃɛʁ absɑ̃t')
      a = described_class.analyser_lignes(['vide truffé d’or en ta chair absente'],
                                          mode: :contemporain).first
      # « d’or » (une syllabe) rejoint le plus court de ses voisins
      expect(a.notation).to include('ˈdɔʁ |-ɑ̃-ta-ˈʃɛʁ')
    end

    it '« de + nom » complément ouvre un groupe (« l’absence | de sens »)' do
      stub_espeak('de l’absence de sens' => 'dəlabsɑ̃sdəsɑ̃s')
      a = described_class.analyser_lignes(['de l’absence de sens'], mode: :contemporain).first
      expect(a.notation).to eq('də-lab-ˈsɑ̃-sə |-də-ˈsɑ̃s') # e de « absence » : 2 consonnes (1.2 b)
    end

    it 'un complément d’une syllabe reste avec son nom, en classique aussi (« peau d’ange »)' do
      stub_espeak('font un reflet sur ta peau d’ange' => 'fɔ̃tœ̃ʁəflɛsyʁtapodɑ̃ʒ')
      a = described_class.analyser_lignes(['font un reflet sur ta peau d’ange'],
                                          mode: :classique).first
      expect(a.notation).to eq('fɔ̃-tœ̃-ʁə-ˈflɛ |-syʁ-ta-ˌpo-ˈdɑ̃ʒ')
    end

    it 'la négation ferme le groupe verbal (« main qui n’est pas | oubliée »)' do
      stub_espeak('main qui n’est pas oubliée' => 'mɛ̃kinɛpazublije')
      a = described_class.analyser_lignes(['main qui n’est pas oubliée'], mode: :contemporain).first
      expect(a.notation).to include('pa |-')
    end

    it 'modal + infinitif : un seul groupe (« peuvent taper »)' do
      stub_espeak('Mes doigts peuvent taper dans le vide' => 'medwapœvtapedɑ̃ləvid')
      a = described_class.analyser_ligne('Mes doigts peuvent taper dans le vide', mode: :contemporain)
      groupe = a.groupes.find { |g| g.tokens.any? { |t| t.surface == 'peuvent' } }
      expect(groupe.tokens.map(&:surface)).to include('taper')
    end

    it '« sa » est un déterminant, « " » une ponctuation' do
      stub_espeak('pour sa correction et son style,' => 'puʁsakɔʁɛksjɔ̃esɔ̃stil')
      a = described_class.analyser_ligne('pour sa correction et son style,', mode: :contemporain)
      expect(a.notation).not_to include('sa |')
      expect(described_class.send(:tokeniser, '"l’unique"').first.nature).to eq(:ponct)
    end

    it '« en » après un mot plein coupe en contemporain (« je prie | en silence »)' do
      stub_espeak('Surtout que je prie en silence' => 'syʁtukəʒəpʁiɑ̃silɑ̃s')
      a = described_class.analyser_lignes(['Surtout que je prie en silence'], mode: :contemporain).first
      expect(a.notation).to include('pʁi |-ɑ̃-si')
    end

    it 'la négation « pas » ne coupe pas le groupe verbal (« ne meurt pas »)' do
      stub_espeak('L’écrivain ne meurt pas :' => 'lekʁivɛ̃nəmœʁpa')
      a = described_class.analyser_lignes(['L’écrivain ne meurt pas :'], mode: :contemporain).first
      expect(a.notation).to include('mœʁ-ˈpa')
    end

    it 'pas de frontière de groupe à l’intérieur d’un mot (span cerveau | alors)' do
      stub_espeak('dans mon cerveau alors que rien' => 'dɑ̃mɔ̃sɛʁvoalɔʁkəʁjɛ̃')
      a = described_class.analyser_lignes(['dans mon cerveau alors que rien'], mode: :contemporain).first
      spans = a.tokens.select { |t| t.nature == :mot }.map { |t| [t.surface, t.debut, t.fin] }
      expect(spans).to eq([['dans', 0, 0], ['mon', 1, 1], ['cerveau', 2, 3],
                           ['alors', 4, 5], ['que', 6, 6], ['rien', 7, 7]])
    end
  end

  describe 'césure sans frontière' do
    # octosyllabe en un seul groupe : pas de frontière après la 4e syllabe
    def octosyllabe(regime)
      syls = %w[a e i o u y a e]
      tokens = syls.each_index.map { |i| Scansion::Accents::Token.new(surface: "m#{i}", nature: :mot, debut: i, fin: i) }
      groupe = Scansion::Accents::Groupe.new(tokens, 7)
      Scansion::Accents::Analyse.new(texte: 'x', syllabes: syls, tokens: tokens, groupes: [groupe],
                                     accents_mots: [], avertissements: [], regime: regime)
    end

    it 'ne signale pas l’absence de frontière à la césure (règle 3.3 i), dans aucun régime' do
      expect(described_class.send(:valider, octosyllabe(:classique))).to be_empty
      expect(described_class.send(:valider, octosyllabe(:contemporain))).to be_empty
    end
  end

  describe 'césure 7//7 du vers de 14' do
    it 'est connue, et reconnue aussi en vers contemporain' do
      expect(described_class::CESURES[14]).to eq(6)
      expect(described_class::CESURES_TOUS_REGIMES).to eq(14 => 6)
    end

    it 'porte l’ictus de césure d’un mot qui la chevauche' do
      syls = %w[a e i o u y a e i o u y a e]
      tokens = [Scansion::Accents::Token.new(surface: 'matinales', nature: :mot, debut: 0, fin: 4),
                Scansion::Accents::Token.new(surface: 'longuement', nature: :mot, debut: 5, fin: 8),
                Scansion::Accents::Token.new(surface: 'merveilles', nature: :mot, debut: 9, fin: 13)]
      expect(described_class.accents_mots(tokens, syls, described_class::CESURES[14])).to eq([4, 6, 13])
    end

    it 'n’a pas d’ictus en vers contemporain, où elle ne vaut que là où un groupe finit' do
      expect(described_class.send(:indice_cesure, 14, contemporain: true)).to be_nil
      expect(described_class.send(:indice_cesure, 14)).to eq(6)
      expect(described_class.send(:indice_cesure, 12, contemporain: true)).to eq(5) # inchangé
    end
  end

  describe '.analyser_ligne' do
    it 'analyse une ligne seule (mode classique par défaut, e muet compté)' do
      stub_espeak('la belle table ronde' => 'labɛltablʁɔ̃d')
      a = described_class.analyser_ligne('la belle table ronde')
      expect(a.texte).to eq('la belle table ronde')
      expect(a.syllabes.size).to eq(6) # la-bɛ-lə-ta-blə-ʁɔ̃d
      expect(a.accents).to eq([5])
      expect(a.accents_mots).to eq([1, 3, 5])
      expect(a.avertissements).to be_empty
    end

    it 'deux régimes explicites : e muet compté en classique, règle 1.2 b en contemporain' do
      stub_espeak('mes pères criaient dessous mes pieds' => 'mepɛʁkʁijɛdəsumepje')
      classique = described_class.analyser_ligne('mes pères criaient dessous mes pieds', mode: :classique)
      contemporain = described_class.analyser_ligne('mes pères criaient dessous mes pieds', mode: :contemporain)
      expect(classique.syllabes.size).to eq(10)   # e de « pères » compté + diérèse pi-je vers le mètre pair 10
      expect(contemporain.syllabes.size).to eq(9) # e de « pères » compté (2 consonnes, 1.2 b), pas de diérèse
    end

    it 'lève ArgumentError avec un mode inconnu' do
      expect { described_class.analyser_ligne('la belle table ronde', mode: :foo) }
        .to raise_error(ArgumentError, /mode inconnu/)
    end

    it ':auto (défaut) détecte :classique sur un vers de 12 syllabes' do
      stub_espeak('C’est la date choisie au fond de ta pensée,' => 'sɛladatʃwaziofɔ̃dətapɑ̃se')
      a = described_class.analyser_ligne('C’est la date choisie au fond de ta pensée,')
      expect(a.syllabes.size).to eq(12)
      expect(a.notation).to eq('sɛ-la-ˈda-tə |-ʃwa-ˈzi |-o-ˈfɔ̃ |-də-ta-pɑ̃-ˈse')
    end

    it ':auto (défaut) détecte :contemporain sur un vers de compte impair' do
      stub_espeak('mes pères criaient dessous mes pieds' => 'mepɛʁkʁijɛdəsumepje')
      a = described_class.analyser_ligne('mes pères criaient dessous mes pieds')
      expect(a.syllabes.size).to eq(9) # comme en :contemporain (e de « pères », 1.2 b)
    end
  end
end

RSpec.describe Scansion::Accents, 'règles de groupement (édition manuelle)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  it '« C’est la date choisie… » : c’est est fonctionnel, le participe ouvre un groupe' do
    stub_espeak('C’est la date choisie au fond de ta pensée,' => 'sɛladatʃwaziofɔ̃dətapɑ̃se')
    a = described_class.analyser_ligne('C’est la date choisie au fond de ta pensée,', mode: :classique)
    expect(a.syllabes.size).to eq(12)
    expect(a.notation).to eq('sɛ-la-ˈda-tə |-ʃwa-ˈzi |-o-ˈfɔ̃ |-də-ta-pɑ̃-ˈse')
  end

  it '« Le dogue Liberté gronde… » : 12 syllabes en classique, la césure ne force pas de frontière (3.3 i)' do
    stub_espeak('Le dogue Liberté gronde et montre ses crocs ;' => 'lədoglibɛʁtegʁɔ̃demɔ̃tʁsekʁo')
    a = described_class.analyser_ligne('Le dogue Liberté gronde et montre ses crocs ;', mode: :classique)
    expect(a.syllabes.size).to eq(12)
    expect(a.notation).to eq('lə-ˌdo-gə-li-bɛʁ-ˌte-ˈgʁɔ̃d |-e-ˈmɔ̃-tʁə |-se-ˈkʁo')
    expect(a.avertissements).to be_empty
  end

  it '« Viens, lève-toi ! Flairant dans l’ombre les escrocs, » : PP puis COD séparés' do
    stub_espeak('Viens, lève-toi ! Flairant dans l’ombre les escrocs,' => 'vjɛ̃lɛvtwaflɛʁɑ̃dɑ̃lɔ̃bʁlezɛskʁo')
    a = described_class.analyser_ligne('Viens, lève-toi ! Flairant dans l’ombre les escrocs,', mode: :classique)
    expect(a.notation).to eq('ˈvjɛ̃ |-lɛ-və-ˈtwa |-flɛ-ˈʁɑ̃ |-dɑ̃-ˈlɔ̃-bʁə |-le-zɛ-ˈskʁo')
  end
end

RSpec.describe Scansion::Accents, 'affinage contemporain (locutions, frontières)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line.strip) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def groupe_de(a, mot)
    a.groupes.find { |g| g.tokens.any? { |t| t.surface == mot } }
  end

  def coupes(vers)
    a = described_class.analyser_ligne(vers, mode: :contemporain)
    a.groupes.map { |g| g.tokens.select { |t| t.nature == :mot }.map(&:surface).join(' ') }
  end

  it 'le sujet inversé ferme le groupe du verbe (« es-tu | encore là », « devient-on | éditeur »)' do
    expect(coupes('Mais pourquoi es-tu encore là.')).to eq(['Mais pourquoi', 'es-tu', 'encore là'])
    expect(coupes('ainsi devient-on éditeur, souvent.')).to eq(%w[ainsi devient-on éditeur souvent])
  end

  it 'après une préposition, le démonstratif ferme son groupe (« pour cela | renonce »)' do
    expect(coupes('et pour cela renonce à briller')).to eq(['et pour cela', 'renonce', 'à briller'])
    expect(coupes('ça résiste encore')).to eq(['ça résiste', 'encore'])
  end

  it '« quoi » après une préposition ferme son groupe (« de quoi | il retourne »)' do
    expect(coupes('un peu de quoi il retourne')).to eq(['un peu', 'de quoi', 'il retourne'])
    expect(coupes('Ce à quoi tous les jours il s’entraîne')).to eq(['Ce à quoi', 'tous les jours', 'il s’entraîne'])
    expect(coupes('à quoi bon partir')).to eq(['à quoi bon', 'partir'])
  end

  it 'une parenthèse au bord d’un mot coupe le groupe, comme une virgule' do
    expect(coupes('écrire des romans (soit dit en passant)')).to eq(['écrire', 'des romans', 'soit dit', 'en passant'])
    a = described_class.analyser_ligne('mes ami(e)s sont là', mode: :contemporain)
    expect(a.tokens.map(&:surface)).not_to include('(')
  end

  it 'le e de « elle » ne se dit pas devant consonne, en vers contemporain' do
    contemporain = described_class.analyser_ligne('je crois qu’elle doive partir', mode: :contemporain)
    classique = described_class.analyser_ligne('je crois qu’elle doive partir', mode: :classique)
    expect(contemporain.syllabes).to include('kɛl')
    expect(classique.syllabes.each_cons(2).to_a).to include(%w[kɛ lə])
  end

  it 'locution soudée : « nulle part » dans un seul groupe' do
    stub_espeak('beaucoup nulle part exprès' => 'bokunylpaʁɛkspʁɛ')
    a = described_class.analyser_ligne('beaucoup nulle part exprès', mode: :contemporain)
    expect(groupe_de(a, 'nulle').tokens.map(&:surface)).to include('part')
  end

  it 'locution soudée : « peu partout » dans un seul groupe' do
    stub_espeak('un peu partout au hasard' => 'œ̃pøpaʁtuoazaʁ')
    a = described_class.analyser_ligne('un peu partout au hasard', mode: :contemporain)
    expect(groupe_de(a, 'peu').tokens.map(&:surface)).to include('partout')
  end

  it '« levé comme » : en contemporain, « comme » ouvre un groupe après un participe (« levé | comme un enfant »)' do
    stub_espeak('lors s’est levé comme un enfant' => 'lɔʁsɛləvekɔmœ̃nɑ̃fɑ̃')
    a = described_class.analyser_ligne('lors s’est levé comme un enfant', mode: :contemporain)
    expect(groupe_de(a, 'levé').tokens.map(&:surface)).not_to include('comme')
  end

  it '« laissée | frotter » : en contemporain, un infinitif après un participe ouvre un groupe' do
    stub_espeak('tu t’es laissée frotter, pousser, déchirer' => 'tytɛlɛsefʁɔtepusedeʃiʁe')
    a = described_class.analyser_ligne('tu t’es laissée frotter, pousser, déchirer', mode: :contemporain)
    expect(groupe_de(a, 'laissée').tokens.map(&:surface)).not_to include('frotter')
  end
end

RSpec.describe Scansion::Accents, 'affinage guidé, round 2 (nom-de-je, ou-presque)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line.strip) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def groupe_de(a, mot)
    a.groupes.find { |g| g.tokens.any? { |t| t.surface == mot } }
  end

  it '« Après tout, | l’autre langage | te ressemble » : la virgule est une frontière dure (contemporain)' do
    stub_espeak('Après tout, l’autre langage te ressemble —' => 'apʁɛtulotʁlɑ̃gaʒtəʁəsɑ̃bl')
    a = described_class.analyser_ligne('Après tout, l’autre langage te ressemble —', mode: :contemporain)
    expect(groupe_de(a, 'l’autre').tokens.map(&:surface)).not_to include('tout')
    # « te » (COD, après un nom) ouvre un nouveau groupe
    expect(groupe_de(a, 'te').tokens.map(&:surface)).not_to include('langage')
  end

  it '« prend soin | du temple » : « prend » (une syllabe) rejoint le mot suivant' do
    stub_espeak('(prend soin du temple en silence et emploie,' => 'pʁɑ̃swɛ̃dytɑ̃plɑ̃silɑ̃seɑ̃plwa')
    a = described_class.analyser_ligne('(prend soin du temple en silence et emploie,', mode: :contemporain)
    expect(groupe_de(a, 'prend').tokens.map(&:surface)).to include('soin')
    expect(groupe_de(a, 'du').tokens.map(&:surface)).to include('temple')
  end

  it '« l’esprit prêtre » : « prêtre » (une syllabe) rejoint son nom (INFINITIF ne vise plus -re)' do
    stub_espeak('l’esprit prêtre, à son meilleur lorsqu’il se tait' => 'lɛspʁipʁɛtʁasɔ̃mɛjœʁloʁskilsətɛ')
    a = described_class.analyser_ligne('l’esprit prêtre, à son meilleur lorsqu’il se tait', mode: :contemporain)
    expect(groupe_de(a, 'l’esprit').tokens.map(&:surface)).to include('prêtre')
  end

  it '« lorsqu’il se tait » : le réfléchi « se » reste collé au groupe précédent' do
    stub_espeak('l’esprit prêtre, à son meilleur lorsqu’il se tait' => 'lɛspʁipʁɛtʁasɔ̃mɛjœʁloʁskilsətɛ')
    a = described_class.analyser_ligne('l’esprit prêtre, à son meilleur lorsqu’il se tait', mode: :contemporain)
    expect(groupe_de(a, 'lorsqu’il').tokens.map(&:surface)).to include('se')
  end

  it '« pas appris | l’histoire » : après ne/pas, un mot en -is est un participe (frontière avant le COD)' do
    stub_espeak('Je n’avais pas appris l’histoire de l’art.' => 'ʒənavɛpazapʁilistwaʁdəlaʁ')
    a = described_class.analyser_ligne('Je n’avais pas appris l’histoire de l’art.', mode: :contemporain)
    expect(groupe_de(a, 'appris').tokens.map(&:surface)).not_to include('l’histoire')
  end
end

RSpec.describe Scansion::Accents, 'régressions (revue de code)' do
  it 'accents_mots est public, comme le documente l’en-tête du module' do
    expect(described_class).to respond_to(:accents_mots)
  end

  it 'les constantes de tête de mot sont accessibles sur le module' do
    expect(described_class::FRAGMENTS_CLITIQUES).to include('l')
    expect('criaient').to match(described_class::TERMINAISONS_VERBE_FINI)
  end

  it 'analyser_lignes ne masque plus un mode invalide' do
    expect { described_class.analyser_lignes(['un vers'], mode: :inconnu) }
      .to raise_error(ArgumentError, /mode inconnu/)
  end

  it 'analyser_lignes en :auto résout le régime une seule fois et le transmet à traiter_lignes' do
    line = 'la belle table ronde'
    allow(Scansion).to receive(:espeak) { |l| l == line ? 'labɛltablʁɔ̃d' : raise(KeyError, l) }
    expect(Scansion).to receive(:traiter_lignes)
      .with(anything, hash_including(mode: :classique)).and_call_original
    described_class.analyser_lignes([line] * 3)
  end
end

RSpec.describe Scansion::Accents, 'positions des tokens dans le texte (char_debut / char_fin)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def positions(analysis)
    analysis.tokens.map { |t| [t.surface, t.char_debut, t.char_fin] }
  end

  it 'repère mots et ponctuation dans le texte d’origine, espaces de tête comprises' do
    texte = '  l’ombre, et le soleil !'
    stub_espeak(texte => 'lɔ̃bʁeləsolɛj')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    expect(positions(a)).to eq([['l’ombre', 2, 8], [',', 9, 9], ['et', 11, 12], ['le', 14, 15],
                                ['soleil', 17, 22], ['!', 24, 24]])
    a.tokens.each { |t| expect(a.texte[t.char_debut..t.char_fin]).to eq(t.surface) }
  end

  it 'garde les positions d’origine malgré la normalisation (chiffres, entités HTML)' do
    texte = 'les 13 rois &amp; les nœuds-coulants'
    stub_espeak('les  treize  rois   les nœuds-coulants' => 'letʁɛzʁwalenøkulɑ̃')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    # le nombre lu en lettres garde la position de ses chiffres
    expect(positions(a)).to eq([['les', 0, 2], ['treize', 4, 5], ['rois', 7, 10], ['les', 18, 20],
                                ['nœuds-coulants', 22, 35]])
    expect(a.tokens.map(&:surface)).to eq(Scansion.normaliser_entree(texte).scan(described_class::REGEXP_MOTS))
  end
end

RSpec.describe Scansion::Accents, 'graphies : lettres de chaque son (Analyse#graphies)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  # [[phones, lettres], ...] par syllabe ; nil = son sans lettre
  def lettres(analysis)
    analysis.graphies.map do |syl|
      syl.map { |g| [g.phones, g.char_debut && analysis.texte[g.char_debut..g.char_fin]] }
    end
  end

  it 'rattache chaque son aux lettres qui l’écrivent, liaison comprise' do
    texte = 'Les amis du beau temps'
    stub_espeak(texte => 'lezamidybotɑ̃')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    expect(lettres(a)).to eq([[%w[l L], %w[e e]], [%w[z s], %w[a a]], [%w[m m], %w[i i]],
                              [%w[d d], %w[y u]], [%w[b b], %w[o eau]], [%w[t t], %w[ɑ̃ em]]])
  end

  it 'rattache les voyelles muettes et les consonnes redoublées au son voisin' do
    texte = 'La douceur de ma sœur'
    stub_espeak(texte => 'ladusœʁdəmasœʁ')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    expect(lettres(a)[2]).to eq([%w[s c], %w[œ eu], %w[ʁ r]])
    expect(lettres(a)[5]).to eq([%w[s s], %w[œ œu], %w[ʁ r]])

    texte = 'homme et fille'
    stub_espeak(texte => 'ɔmefij')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    expect(lettres(a).first).to eq([%w[ɔ o], %w[m mm]]) # h muet : sans son
  end

  it 'garde les positions d’origine (espaces de tête, chiffres, entités HTML) ; x -> k+s' do
    texte = '  la douceur, 31 &amp; extrêmes'
    stub_espeak('  la douceur,  trente et un    extrêmes' => 'ladusœʁtʁɑ̃teœ̃ɛkstʁɛm')
    a = described_class.analyser_ligne(texte, mode: :contemporain)
    # trente et un : sons portés par les chiffres « 31 »
    expect(lettres(a)).to eq([[%w[l l], %w[a a]], [%w[d d], %w[u ou]], [%w[s c], %w[œ eu], %w[ʁ r]],
                              [%w[t 31], %w[ʁ 31], %w[ɑ̃ 31], %w[t 31]], [%w[e 31]], [%w[œ̃ 31]],
                              [%w[ɛ e], %w[k x]], [%w[s x], %w[t t], %w[ʁ r], %w[ɛ ê], %w[m m]]])
    expect(a.graphies.flatten.first.char_debut).to eq(2)
  end

  it 'lit l’heure et, en lecture :tous, le nombre en fin de vers ; leurs sons portent tout l’empan' do
    stub_espeak('Paris, c’est  une heure vingt-trois ' => 'paʁisɛtynœʁvɛ̃tʁwa')
    a = described_class.analyser_ligne('Paris, c’est 1h23', mode: :contemporain)
    expect(a.tokens.select { |t| t.char_debut == 13 }.map(&:surface)).to eq(%w[une heure vingt-trois])
    expect(lettres(a).last(4).flatten(1).map(&:last).uniq).to eq(['1h23'])

    stub_espeak('j’en ai  quarante ,' => 'ʒɑ̃nekaʁɑ̃t', 'j’en ai  ,' => 'ʒɑ̃ne')
    expect(described_class.analyser_ligne('j’en ai 40,', mode: :contemporain).syllabes.size).to eq(2)
    a = described_class.analyser_ligne('j’en ai 40,', mode: :contemporain, nombres: :tous)
    expect(a.syllabes).to eq(%w[ʒɑ̃ ne ka ʁɑ̃t])
    expect(lettres(a).last.map(&:last)).to eq(%w[40 40 40])
    expect(Scansion::Nombres.lecture).to eq(:prudente)
  end

  it 'vaut nil quand la scansion n’a pas pu aligner les lettres' do
    stub_espeak('aiguille' => 'ɛgyij')
    a = described_class.analyser_ligne('aiguille', mode: :contemporain)
    expect(a.graphies).to be_nil
  end

  describe 'lecture imposée (transcriptions:)' do
    it 'recalcule groupes et accents à partir des syllabes données' do
      allow(Scansion).to receive(:espeak).and_return('ynɔ̃bʁəʁɔzepaldəvjɛjdam')
      lue = { 0 => 'yn-ɔ̃-bʁə-ʁɔz-e-ˈpa-lə | də-vjɛj-dam' }
      vers = ['une ombre rose et pâle de vieille dame']
      a = described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: lue)
      expect(a.first.syllabes).to eq(%w[yn ɔ̃ bʁə ʁɔz e pa lə də vjɛj dam])
      expect(a.first.accents.last).to eq(9)
      expect(a.first.tokens.find { |t| t.surface == 'pâle' }.then { |t| [t.debut, t.fin] }).to eq([5, 6])
    end

    # une(0) ombre(1-2) rose(3) et(4) pâle(5-6) de(7) vieille(8) dame(9)
    describe 'avec accents (ˈ) et groupes (|) marqués à la main' do
      let(:vers) { ['une ombre rose et pâle de vieille dame'] }

      before { allow(Scansion).to receive(:espeak).and_return('ynɔ̃bʁəʁɔzepaldəvjɛjdam') }

      def lire(lecture)
        described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: { 0 => lecture }).first
      end

      def resume(analyse) = [Scansion::Rythme.signature(analyse), analyse.accents, analyse.temps.to_a]

      it 'relire la lecture calculée, marques comprises, redonne la même analyse' do
        calculee = described_class.analyser_lignes(vers, mode: :contemporain).first
        expect(resume(lire(calculee.notation_temps))).to eq(resume(calculee))
      end

      it '« | » coupe les groupes, « ˈ » place leurs accents' do
        a = lire('yn-ˈɔ̃-bʁə |-ʁɔz-e-ˈpa-lə |-də-vjɛj-ˈdam')
        expect(resume(a)).to eq([[3, 4, 3], [1, 5, 9], [1, 5, 9]])
        expect(a.notation_temps).to eq('yn-ˈɔ̃-bʁə |-ʁɔz-e-ˈpa-lə |-də-vjɛj-ˈdam')
      end

      it 'une coupe avant le e final du mot le fait passer au groupe suivant' do
        a = lire('yn-ˈɔ̃ |-bʁə-ʁɔz-e-ˈpa-lə |-də-vjɛj-ˈdam') # « om | bre »
        expect(Scansion::Rythme.signature(a)).to eq([2, 5, 3])
        expect(a.notation_temps).to eq('yn-ˈɔ̃ |-bʁə-ʁɔz-e-ˈpa-lə |-də-vjɛj-ˈdam')
      end

      it 'sans « | », le vers marqué est un seul groupe' do
        expect(resume(lire('yn-ɔ̃-bʁə-ʁɔz-e-pa-lə-də-vjɛj-ˈdam'))).to eq([[10], [9], [9]])
      end

      it 'un « ˈ » de plus dans un groupe est un temps, pas un second accent de groupe' do
        expect(resume(lire('yn-ˈɔ̃-bʁə-ʁɔz-e-ˈpa-lə |-də-vjɛj-ˈdam'))).to eq([[7, 3], [5, 9], [1, 5, 9]])
      end
    end
  end

  describe 'lecture imposée sur un vers à affriquée (un job)' do
    it 'la coupe marquée après « demander » y reste' do
      allow(Scansion).to receive(:espeak).and_return('puʁlyidəmɑ̃deʁœ̃dʒɔbokylo')
      vers = ['pour lui demander un job, au culot,']
      lue = 'pur-lɥi-də-mɑ̃-ˈde|œ̃d-ˈʒɔb|o-ky-ˈlo'
      a = described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: { 0 => lue }).first
      expect(a.groupes.map(&:fin)).to eq([4, 6, 9])
      expect(a.tokens.select { |t| t.nature == :mot }.map { |t| [t.debut, t.fin] })
        .to eq([[0, 0], [1, 1], [2, 4], [5, 5], [6, 6], [7, 7], [8, 9]])
    end
  end

  describe 'lecture imposée aux syllabes changées (alignement des mots par l’IPA)' do
    it 'aligne un mot contenant un g (espeak écrit « ɡ » U+0261, les syllabes « g »)' do
      allow(Phonemizer).to receive(:phonemize) do |mots, **|
        mots.map do |m|
          { 'je' => 'ʒə', 'veux' => 'vø', 'dire' => 'diʁ', 'noir' => 'nwaʁ',
            "d'immigration" => "dimi\u0261\u0281asj\u0254\u0303", 'récente' => 'ʁesɑ̃t' }.fetch(m)
        end
      end
      allow(Scansion).to receive(:espeak).and_return('ʒəvødiʁənwaʁdimigʁasjɔ̃ʁesɑ̃t')
      vers = ["Je veux dire noir d'immigration récente"]
      lue = 'ʒə-vø-diʁ-ˈnwaʁ |-di-mi-gʁa-ˈsjɔ̃ |-ʁe-ˈsɑ̃t'
      a = described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: { 0 => lue }).first
      expect(a.avertissements).to be_empty
      expect(a.tokens.find { |t| t.surface == "d'immigration" }.then { |t| [t.debut, t.fin] }).to eq([4, 7])
    end
  end

  describe 'lecture imposée sur un vers non aligné (reprise au mot suivant)' do
    it 'donne au mot non apparié les syllabes jusqu’au mot suivant retrouvé' do
      allow(Phonemizer).to receive(:phonemize) do |mots, **|
        mots.map do |m|
          { 'ou' => 'u', 'mohammed' => '(en)məʊhamɪd(fr)', 'va' => 'va', 'donc' => 'dɔ̃k', 'tuer' => 'tye' }.fetch(m)
        end
      end
      allow(Scansion).to receive(:espeak).and_return('uqqqvadɔ̃ktye')
      vers = ['ou Mohammed, va donc tuer']
      lue = 'u-mo-a-ˈmɛd | va-dɔ̃k-ty-ˈe'
      a = described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: { 0 => lue }).first
      expect(a.tokens.select { |t| t.nature == :mot }.map { |t| [t.debut, t.fin] })
        .to eq([[0, 0], [1, 3], [4, 4], [5, 5], [6, 7]])
      expect(a.groupes.map { |g| [g.debut, g.fin] }).to eq([[0, 3], [4, 7]])
    end
  end

  describe 'lecture imposée aux syllabes changées (mots reportés de la lecture calculée)' do
    vers = "M'absenter un cycle le requiert entièrement"
    mots = ->(a) { a.tokens.select { |t| t.nature == :mot }.to_h { |t| [t.surface, [t.debut, t.fin]] } }

    it 'retirer un e garde les mots et les groupes à leur place (« entièr(e)ment »)' do
      calcule = described_class.analyser_lignes([vers], mode: :contemporain).first
      lue = calcule.notation_temps.sub('ʁə-ˈmɑ̃', 'ʁˈmɑ̃')
      a = described_class.analyser_lignes([vers], mode: :contemporain, transcriptions: { 0 => lue }).first
      expect(a.avertissements).to be_empty
      expect(a.notation_temps).to eq(lue.sub('ʁˈmɑ̃', 'ˈʁmɑ̃'))
      attendus = mots.call(calcule).merge('entièrement' => [9, 11])
      expect(mots.call(a)).to eq(attendus)
    end

    it 'reporte les lettres sur les phones imposés (« vit(e) », « court‿aussi » resyllabé)' do
      ligne = "Mon chien court aussi vite qu'un lièvre"
      calcule = described_class.analyser_lignes([ligne], mode: :contemporain).first
      expect(calcule.syllabes).to eq(%w[mɔ̃ ʃjɛ̃ kuʁ o si vi tə kœ̃ ljɛvʁ])
      lue = { 0 => 'mɔ̃-ʃjɛ̃-ku-ʁo-si-vit-kœ̃-ljɛvʁ' }
      a = described_class.analyser_lignes([ligne], mode: :contemporain, transcriptions: lue).first
      lettres = a.graphies.map { |syl| syl.map { |g| g.char_debut && ligne[g.char_debut..g.char_fin] } }
      expect(lettres[2..5]).to eq([%w[c ou], %w[r au], %w[ss i], %w[v i t]])
    end

    it 'un phone ajouté n’a pas de lettres' do
      ligne = "Mon chien court aussi vite qu'un lièvre"
      lue = { 0 => 'mɔ̃-ʃi-jɛ̃-kuʁ-o-si-vi-tə-kœ̃-ljɛvʁ' }
      a = described_class.analyser_lignes([ligne], mode: :contemporain, transcriptions: lue).first
      expect(a.graphies[1].map { |g| [g.phones, g.char_debut] }).to eq([['ʃ', 4], ['i', nil]])
      expect(a.graphies[2].map(&:phones)).to eq(%w[j ɛ̃])
    end

    it 'garde la coupe après une ponctuation (« cuivre , | tes rives »)' do
      lue = 'ta-ʃvə-lyʁ-ˈkyivʁ |-te-ˈʁiv'
      cuivre = ['Ta chevelure cuivre, tes rives']
      a = described_class.analyser_lignes(cuivre, mode: :contemporain, transcriptions: { 0 => lue }).first
      expect(a.notation_temps).to eq(lue)
      expect(a.groupes.map(&:fin)).to eq([3, 5])
    end

    def resultat(phones, spans = nil)
      Scansion::Resultat.new(texte: '', brut: phones.delete('-'), phones: phones, syllabes: phones.split('-').size,
                             aligne: true, dierese: 0, etendues_mots: spans, graphies: nil)
    end

    let(:calcule) do
      resultat('mab-sɑ̃-teʁ-ɑ̃-tjɛ-ʁə-mɑ̃',
               [{ mot: 'm', debut: 0, fin: -1 }, { mot: 'absenter', debut: 0, fin: 2 },
                { mot: 'entièrement', debut: 3, fin: 6 }])
    end

    it 'reporte les mots sur une syllabe retirée, fondue dans sa voisine' do
      r = Scansion.transposer_etendues(resultat('mab-sɑ̃-teʁ-ɑ̃-tjɛʁ-mɑ̃'), calcule)
      expect(r.etendues_mots.map { |e| [e[:debut], e[:fin]] }).to eq([[0, -1], [0, 2], [3, 5]])
    end

    it 'donne une syllabe ajoutée (diérèse) au mot qui la porte' do
      r = Scansion.transposer_etendues(resultat('mab-sɑ̃-teʁ-ɑ̃-ti-jɛ-ʁə-mɑ̃'), calcule)
      expect(r.etendues_mots.map { |e| [e[:debut], e[:fin]] }).to eq([[0, -1], [0, 2], [3, 7]])
    end

    it 'laisse la lecture sans étendues si la lecture calculée n’en a pas' do
      impose = resultat('a-b')
      expect(Scansion.transposer_etendues(impose, resultat('a-b-c'))).to be(impose)
    end
  end

  describe 'lecture imposée : coupe dans un mot avant son e final' do
    let(:vers) { ['Et qui laisse le corps à ce point démuni'] }
    let(:lire) do
      ->(lue) { described_class.analyser_lignes(vers, mode: :contemporain, transcriptions: { 0 => lue }).first }
    end

    it 'garde la coupe avant le e de « laisse » : 3 3 3 3' do
      a = lire.call('e-ki-ˈlɛ-|sə -lə-ˈkɔʁ |-a-sə-ˈpwɛ̃ |-de-my-ˈni')
      expect(Scansion::Rythme.signature(a)).to eq([3, 3, 3, 3])
      expect(a.notation_temps).to eq('e-ki-ˈlɛ |-sə-lə-ˈkɔʁ |-a-sə-ˈpwɛ̃ |-de-my-ˈni')
      expect(a.groupes.map { |g| [g.debut, g.fin] }).to eq([[0, 2], [3, 5], [6, 8], [9, 11]])
      expect(a.avertissements).to be_empty
      expect(lire.call(a.notation_temps).notation_temps).to eq(a.notation_temps) # relecture stable
    end

    it 'une autre coupe dans un mot ferme le groupe à la fin du mot (« dé | muni »)' do
      a = lire.call('e-ki-ˈlɛ-sə-lə-ˈkɔʁ |-a-sə-ˈpwɛ̃ |-de-|my-ˈni')
      expect(a.groupes.last.fin).to eq(11)
      expect(Scansion::Rythme.signature(a)).to eq([6, 3, 3])
    end
  end

  describe 'Scansion.marques_lecture' do
    it 'relève les syllabes accentuées et les coupes de groupe' do
      expect(Scansion.marques_lecture('mɔ̃-nɑ̃-ˈfɑ̃ |-ma-ˈsœʁ')).to eq(accents: [2, 4], coupes: [2])
      expect(Scansion.marques_lecture('la-ˈmɛ / mə-ˈma')).to eq(accents: [1, 3], coupes: [1])
    end

    it 'vaut nil sans marque (groupes et accents calculés)' do
      expect(Scansion.marques_lecture('mɔ̃-nɑ̃-fɑ̃-ma-sœʁ')).to be_nil
    end

    it 'ignore une coupe en fin de vers' do
      expect(Scansion.marques_lecture('ma-ˈsœʁ |')).to eq(accents: [1], coupes: [])
    end
  end
end

RSpec.describe Scansion::Accents, 'frontière sujet | verbe (règle 3.3 f, classique)' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line.strip) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def notation(texte, ipa, mode: :classique)
    stub_espeak(texte => ipa)
    described_class.analyser_ligne(texte, mode: mode).notation
  end

  it 'coupe avant un -ent muet (3e personne du pluriel), pas avant un -ent prononcé' do
    expect(notation('Les étoiles du soir brillent dans le ciel noir', 'lezetwaldyswaʁbʁijdɑ̃ləsjɛlnwaʁ'))
      .to eq('le-ze-ˈtwa-lə |-dy-ˈswaʁ |-ˈbʁi-jə |-dɑ̃-lə-ˌsjɛl-ˈnwaʁ')
    expect(notation('Les vents violents soufflent sur la mer', 'levɑ̃vjolɑ̃suflsyʁlamɛʁ'))
      .to eq('le-ˌvɑ̃-vi-jo-ˈlɑ̃ |-ˈsu-flə |-syʁ-la-ˈmɛʁ')
  end

  it 'coupe avant un imparfait en -ait, un futur, un sujet inversé' do
    expect(notation('Tandis que les repus commençaient de se tordre', 'tɑ̃dikəleʁəpykɔmɑ̃sɛdəsətɔʁdʁ'))
      .to eq('tɑ̃-di-kə-le-ʁə-ˈpy |-kɔ-mɑ̃-ˈsɛ |-də-sə-ˈtɔʁdʁ')
    expect(notation('Le vent du large emplira les voiles blanches', 'ləvɑ̃dylaʁʒɑ̃pliʁalevwalblɑ̃ʃ'))
      .to eq('lə-ˈvɑ̃ |-dy-ˈlaʁʒ |-ɑ̃-pli-ʁa-le-ˌvwa-lə-ˈblɑ̃ʃ')
  end

  it 'ne coupe pas avant un nom en -ait (« portrait parfait ») ni un nom en -ia' do
    expect(notation('Un portrait parfait de ma mère', 'œ̃pɔʁtʁɛpaʁfɛdəmamɛʁ')).to eq('œ̃-pɔʁ-tʁɛ-paʁ-ˈfɛ |-də-ma-ˈmɛʁ')
    expect(notation('Comme un camélia rose', 'kɔmœ̃kameljaʁɔz')).to eq('kɔm-œ̃-ka-me-lja-ˈʁɔz')
  end

  it 'garde le verbe avec son complément ou son sujet inversé (« Mirabeau | coule la Seine »)' do
    expect(notation('Sous le pont Mirabeau coule la Seine', 'suləpɔ̃miʁabokuləlasɛn'))
      .to eq('su-lə-pɔ̃-mi-ʁa-ˈbo |-ˌku-lə-la-ˈsɛn')
  end

  it 'laisse la coupe du déterminant quand le verbe n’a pas ouvert de groupe (« font hâter | le pas »)' do
    expect(notation('Les Amours font hâter le pas', 'lezamuʁfɔ̃ateləpa')).to eq('le-za-ˌmuʁ-fɔ̃-a-ˈte |-lə-ˈpa')
  end

  it 'laisse la coupe quand le verbe finit sur la césure (« empourprait | mes vêtements »)' do
    expect(notation('Le couchant empourprait mes vêtements de deuil', 'ləkuʃɑ̃ɑ̃puʁpʁɛmevɛtəmɑ̃dədœj'))
      .to eq('lə-ku-ˈʃɑ̃ |-ɑ̃-puʁ-ˈpʁɛ |-me-vɛ-tə-ˈmɑ̃ |-də-ˈdœj')
  end

  it 'coupe avant un verbe pris entre un groupe nominal et un déterminant (présent en -e, -d)' do
    expect(notation('Vienne la nuit sonne l’heure', 'vjɛnlanyisɔnlœʁ')).to eq('vi-ˈjɛ-nə |-la-ˈnyi |-ˌsɔ-nə-ˈlœʁ')
    expect(notation('Le silence étend son velours', 'ləsilɑ̃setɑ̃sɔ̃vəluʁ')).to eq('lə-si-ˈlɑ̃s |-ˌe-tɑ̃-sɔ̃-və-ˈluʁ')
  end

  it 'ne prend pas pour un verbe un mot qui n’en a pas la fin (« le sang glorieux les arrose »)' do
    expect(notation('Le sang glorieux les arrose', 'ləsɑ̃gloʁjølezaʁɔz')).to eq('lə-ˌsɑ̃-glo-ˌʁi-ˈjø |-le-za-ˈʁɔz')
  end

  it 'coupe avant un pronom toujours sujet après un mot plein, pas après un mot fonctionnel' do
    expect(notation('Les jours s’en vont je demeure', 'leʒuʁsɑ̃vɔ̃ʒədəmœʁ')).to eq('le-ˈʒuʁ |-sɑ̃-ˈvɔ̃ |-ʒə-də-ˈmœʁ')
    expect(notation('Je sais qui je suis et je reste', 'ʒəsɛkiʒəsyizeʒəʁɛst'))
      .to eq('ʒə-ˈsɛ |-ki-ʒə-ˈsyi |-ze-ʒə-ˈʁɛst')
    expect(notation('Demain je pars pour la ville', 'dəmɛ̃ʒəpaʁpuʁlavil', mode: :contemporain))
      .to eq('də-ˈmɛ̃ |-ʒə-ˈpaʁ |-puʁ-la-ˈvil')
  end

  it 'fait passer les clitiques préverbaux avec le verbe' do
    expect(notation('Des ondulations leur donna la mollesse.', 'dezɔ̃dylasjɔ̃lœʁdɔnalamɔlɛs'))
      .to eq('de-zɔ̃-dy-la-si-ˈjɔ̃ |-lœʁ-dɔ-ˈna |-la-mɔ-ˈlɛs')
    expect(notation('Les flots se brisent sur les rochers noirs', 'leflosəbʁizsyʁleʁoʃenwaʁ'))
      .to eq('le-ˈflo |-sə-ˈbʁi-zə |-syʁ-le-ʁo-ˌʃe-ˈnwaʁ')
  end

  it 'envoie une conjonction seule vers la suite, mais laisse un adverbe finir son groupe (3.3 g)' do
    expect(notation('Que l’ennui vient d’entrer et que le plaisir sort,', 'kəlɑ̃nyivjɛ̃dɑ̃tʁeekələplɛziʁsɔʁ'))
      .to eq('kə-lɑ̃-ˈnyi |-ˌvjɛ̃-dɑ̃-ˈtʁeʁ |-e-kə-lə-plɛ-ˌziʁ-ˈsɔʁ')
    expect(notation('Sachant plus que la leçon donnée,', 'saʃɑ̃plykəlaləsɔ̃dɔne'))
      .to eq('sa-ˌʃɑ̃-ˈply |-kə-la-lə-ˌsɔ̃-dɔ-ˈne')
  end

  it 'lit « or » après un déterminant comme un nom, pas comme la conjonction' do
    expect(notation('Je célèbre cet or, parure de ton sein.', 'ʒəselɛbʁsɛtɔʁpaʁyʁdətɔ̃sɛ̃'))
      .to eq('ʒə-se-ˈlɛ-bʁə |-sɛ-ˈtɔʁ |-pa-ˈʁy-ʁə |-də-tɔ̃-ˈsɛ̃')
  end

  it 'ne s’applique pas en contemporain (frontiere_mots_pleins y sépare, plus faiblement)' do
    expect(notation('Les vents violents soufflent sur la mer', 'levɑ̃vjolɑ̃suflsyʁlamɛʁ', mode: :contemporain))
      .to eq('le-ˈvɑ̃ |-vjo-ˌlɑ̃-ˈsufl |-syʁ-la-ˈmɛʁ')
  end
end

RSpec.describe Scansion::Accents, 'participe après un nom : terminaisons de nom exclues (règle 3.3 f, classique)' do
  def notation(texte, ipa)
    allow(Scansion).to receive(:espeak) do |line|
      { texte => ipa }.fetch(line.strip) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
    described_class.analyser_ligne(texte, mode: :classique).notation
  end

  it 'ne coupe pas avant un nom en voyelle + u ou en -ui (« grand oiseau », « sombre ennui »)' do
    expect(notation('Le grand oiseau des mers passe au-dessus des flots', 'ləgʁɑ̃twazodemɛʁpasodəsydeflo'))
      .to eq('lə-ˌgʁɑ̃-twa-ˈzo |-de-ˌmɛʁ-ˈpas |-o-də-sy-de-ˈflo')
    expect(notation('Et mon sombre ennui monte avec la nuit noire', 'emɔ̃sɔ̃bʁɑ̃nyimɔ̃tavɛklanyinwaʁ'))
      .to eq('e-mɔ̃-ˌsɔ̃bʁ-ɑ̃-ˌnyi-ˈmɔ̃t |-a-vɛk-la-nyi-ˈnwaʁ')
  end

  it 'ne coupe pas avant un adjectif en -que ou -eu, ni avant un nom en -oi (« fleur antique », « ciel bleu »)' do
    expect(notation('La fleur antique dort sous le ciel bleu des soirs', 'laflœʁɑ̃tikdɔʁsuləsjɛlblødeswaʁ'))
      .to eq('la-ˌflœʁ-ɑ̃-ˌti-kə-ˈdɔʁ |-su-lə-ˌsjɛl-ˈblø |-de-ˈswaʁ')
    expect(notation('Le vieux roi pleurait sous la voûte ébranlée', 'ləvjøʁwapløʁɛsulavutebʁɑ̃le'))
      .to eq('lə-vi-ˌjø-ˈʁwa |-plø-ˈʁɛ |-su-la-ˌvut-e-bʁɑ̃-ˈle')
  end

  it 'coupe avant un article élidé, que le participe ne couvre plus (« lion | l’effroi »)' do
    expect(notation('Tu donnes au lion l’effroi de ses regards,', 'tydɔnzoljɔ̃lefʁwadəseʁəgaʁ'))
      .to eq('ty-ˈdɔ-nə |-zo-li-ˈjɔ̃ |-le-ˈfʁwa |-də-se-ʁə-ˈgaʁ')
  end

  it 'coupe toujours avant un vrai participe (« la date | choisie »)' do
    expect(notation('La date choisie au fond de ta pensée', 'ladatʃwaziofɔ̃dətapɑ̃se'))
      .to eq('la-ˈda-tə |-ʃwa-ˈzi |-o-ˈfɔ̃ |-də-ta-pɑ̃-ˈse')
  end

  it 'ne coupe pas avant un participe ou un adjectif sans complément (« sera l’ombre infinie », « vent glacé »)' do
    expect(notation('Cet azur qui ce soir sera l’ombre infinie', 'sɛtazyʁkisəswaʁsəʁalɔ̃bʁɛ̃fini'))
      .to eq('sɛ-ta-ˈzyʁ |-ki-sə-ˈswaʁ |-sə-ʁa-ˌlɔ̃bʁ-ɛ̃-fi-ˈni')
    expect(notation('Pendant qu’un vent glacé pleurait dans le grand orme', 'pɑ̃dɑ̃kœ̃vɑ̃glasepløʁɛdɑ̃ləgʁɑ̃tɔʁm'))
      .to eq('pɑ̃-dɑ̃-kœ̃-ˌvɑ̃-gla-ˈse |-plø-ˈʁɛ |-dɑ̃-lə-ˌgʁɑ̃-ˈtɔʁm')
  end

  it 'coupe sans complément quand le nom finit sur la césure de l’alexandrin (« un chef | hardi »)' do
    expect(notation('En attendant qu’un chef hardi les commandât', 'ɑ̃natɑ̃dɑ̃kœ̃ʃɛfaʁdilekɔmɑ̃da'))
      .to eq('ɑ̃-na-tɑ̃-ˈdɑ̃ |-kœ̃-ˈʃɛf |-aʁ-ˈdi |-le-kɔ-mɑ̃-ˈda')
  end

  it 'coupe sans complément avant un verbe à pronom élidé ou une comparaison (« t’oublie », « aussi bien que »)' do
    expect(notation('Et Colette t’oublie', 'ekolɛttubli')).to eq('e-ko-ˈlɛ-tə |-tu-ˈbli')
    expect(notation('Les deux jarrets tendus aussi bien que les bras', 'ledøʒaʁɛtɑ̃dyosibjɛ̃kəlebʁa'))
      .to eq('le-dø-ʒa-ˌʁɛ-tɑ̃-ˈdy |-o-ˌsi-ˌbjɛ̃-kə-le-ˈbʁa')
  end

  it 'garde l’adjectif antéposé avec son nom (« d’un seul mot | l’abîme », « du bel esprit »)' do
    expect(notation('Et tarir d’un seul mot l’abîme intarissable', 'etaʁiʁdœ̃sœlmolabimɛ̃taʁisabl'))
      .to eq('e-ta-ˈʁiʁ |-dœ̃-ˌsœl-ˈmo |-la-ˌbim-ɛ̃-ta-ʁi-ˈsabl')
    expect(notation('Courez du bel esprit la carrière épineuse', 'kuʁedybɛlɛspʁilakaʁjɛʁepinøz'))
      .to eq('ku-ˈʁe |-dy-ˌbɛl-ɛ-ˈspʁi |-la-ka-ˌʁjɛʁ-e-pi-ˈnøz')
  end

  it 'pas en contemporain, où le lecteur coupe (« un petit | plaisir »)' do
    allow(Scansion).to receive(:espeak) { 'œ̃pətiplɛziʁtudəmɛm' }
    expect(described_class.analyser_ligne('un petit plaisir tout de même', mode: :contemporain).notation)
      .to eq('œ̃-pə-ˈti |-ˌplɛ-ˈziʁ |-tu-də-ˈmɛm')
  end
end
