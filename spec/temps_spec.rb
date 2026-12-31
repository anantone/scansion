# frozen_string_literal: true

require 'spec_helper'
require 'scansion/accents'

# Couche des temps (docs/scansion_rules.txt, 3.5 ; lib/scansion/temps.rb)
RSpec.describe Scansion::Accents, 'temps et mesures' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  def analyse(texte, ipa)
    stub_espeak(texte => ipa)
    described_class.analyser_ligne(texte, mode: :contemporain)
  end

  it 'met un temps sur chaque accent de groupe' do
    a = analyse('et ce n’est pas un paradoxe', 'esənɛpazœ̃paʁadɔks')
    expect(a.temps).to include(*a.accents)
  end

  it 'par défaut, les temps sont les seuls accents de groupe (temps intercalés désactivés)' do
    a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
    expect(a.temps).to eq(a.accents)
    expect(a.notation_temps).to eq('la-mɛ-mə-ma-ti-ˈne |-dɑ̃-ˈfɑ̃s')
  end

  describe 'temps intercalés (TEMPS_INTERCALES, désactivés par défaut)' do
    before { stub_const('Scansion::Accents::TEMPS_INTERCALES', true) }

    it 'alterne les temps de deux en deux, initiale de mot comprise (MA-tinée)' do
      a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
      expect(a.temps).to eq([1, 3, 5, 7])
      expect(a.notation_temps).to eq('la-ˈmɛ-mə-ˈma-ti-ˈne |-dɑ̃-ˈfɑ̃s')
    end

    it 'évite le heurt avant l’accent de groupe : DE-viens VIEUX' do
      a = analyse('Et puis tu deviens vieux', 'epyitydəvjɛ̃vjø')
      expect(a.temps).to eq([1, 3, 5])
      expect(a.notation_temps).to eq('e-ˈpyi-ty-ˈdə-vjɛ̃-ˈvjø') # ˌ sans temps : non marqué
    end

    it 'coupe la mesure après son temps, à l’intérieur du mot (souf / fles)' do
      a = analyse('s’arma de souffles courts', 'saʁmadəsuflkuʁ')
      expect(a.mesures).to eq([[0, 1], [2, 3], [4, 5]])
      expect(a.notation_temps).to eq('saʁ-ˈma |-də-ˈsu-flə-ˈkuʁ')
    end
  end

  describe 'mesures : le e posttonique (règle 3.5 e)' do
    def classique(texte, ipa)
      stub_espeak(texte => ipa)
      described_class.analyser_ligne(texte, mode: :classique)
    end

    it 'ouvre la mesure suivante (coupe enjambante) : ˈtɔ / nə-ˈplœ / ʁə-syʁ-ˈnu' do
      a = classique('Comme le vent d’automne pleurent sur nous', 'kɔmləvɑ̃dotɔnplœʁsyʁnu')
      expect(a.notation).to eq('kɔ-mə-lə-ˈvɑ̃ |-do-ˈtɔ-nə |-ˈplœ-ʁə |-syʁ-ˈnu')
      expect(a.mesures).to eq([[0, 3], [4, 5], [6, 7], [8, 10]])
      expect(Scansion::Rythme.signature(a)).to eq([4, 3, 2, 2])
      expect(Scansion::Rythme.signature_mesures(a)).to eq([4, 2, 2, 3])
    end

    it 'reste dans sa mesure devant une pause (coupe lyrique) : la ˈʁo-zə, / ˈblɑ̃ʃ' do
      a = classique('La rose, blanche et pure', 'laʁɔzblɑ̃ʃepyʁ')
      expect(a.mesures).to eq([[0, 2], [3, 5]])
      expect(Scansion::Rythme.signature_mesures(a)).to eq([3, 3])
    end

    it 'ne prolonge pas jusqu’à la pause un temps placé plus tôt dans le mot (ˈly / ti-li-ˈze),)' do
      stub_espeak('la faire et l’utiliser),' => 'lafɛʁelytilize')
      lue = { 0 => 'la-ˈfɛʁ |-e-ˈly-ti-li-ˈze' }
      a = described_class.analyser_lignes(['la faire et l’utiliser),'], mode: :contemporain, transcriptions: lue).first
      expect(a.mesures).to eq([[0, 1], [2, 3], [4, 6]])
      expect(Scansion::Rythme.signature_mesures(a)).to eq([2, 2, 3])
    end
  end

  describe 'mesures du vers contemporain : le e va à la mesure la plus courte (règle 3.5 f)' do
    def lu(texte, ipa, lecture)
      stub_espeak(texte => ipa)
      described_class.analyser_lignes([texte], mode: :contemporain, transcriptions: { 0 => lecture }).first
    end

    it 'reste avec son mot quand la mesure d’avant est la plus courte : la-ˈpɔʁ-tə / ki-sə-ˈfɛʁm' do
      a = lu('la porte qui se ferme en bas', 'lapɔʁtkisəfɛʁmɑ̃ba', 'la-ˈpɔʁ-tə |-ki-sə-ˈfɛʁm |-ɑ̃-ˈba')
      expect(a.mesures).to eq([[0, 2], [3, 5], [6, 7]])
      expect(Scansion::Rythme.signature_mesures(a)).to eq([3, 3, 2])
      expect(a.mesures(equilibre: false)).to eq([[0, 1], [2, 5], [6, 7]])
    end

    it 'ouvre la mesure suivante quand elle est la plus courte : də-la-ˈta / blə-ˈʁɔ̃d' do
      a = lu('au milieu de la table ronde', 'omiljødəlatablʁɔ̃d', 'o-mi-ˈljø |-də-la-ˈta-blə |-ˈʁɔ̃d')
      expect(a.mesures).to eq([[0, 2], [3, 5], [6, 7]])
      expect(a.mesures).to equal(a.mesures(equilibre: false))
    end

    it 'reste avec son mot à égalité : la-ˈlɑ̃-pə / dy-ˈswaʁ' do
      a = lu('la lampe du soir', 'lalɑ̃pdyswaʁ', 'la-ˈlɑ̃-pə |-dy-ˈswaʁ')
      expect(a.mesures).to eq([[0, 2], [3, 4]])
    end

    it 'compte la mesure d’avant depuis la coupe précédente : ˈvi-də reste après ˈʃɑ̃ / bʁə' do
      a = lu('dans la chambre vide du matin', 'dɑ̃laʃɑ̃bʁviddymatɛ̃', 'dɑ̃-la-ˈʃɑ̃-bʁə |-ˈvi-də |-dy-ma-ˈtɛ̃')
      expect(Scansion::Rythme.signature_mesures(a)).to eq([3, 3, 3])
      expect(Scansion::Rythme.signature_mesures(a)).not_to eq(a.mesures(equilibre: false).map { |d, f| f - d + 1 })
    end

    it 'garde la coupe lyrique devant une pause, et la fin de groupe mise à la main avant le e' do
      a = lu('la rose, qui s’en va', 'laʁozkisɑ̃va', 'la-ˈʁo-zə |-ki-sɑ̃-ˈva')
      expect(a.mesures).to eq([[0, 2], [3, 5]])
      b = lu('notre maison de campagne', 'nɔtʁmɛzɔ̃dəkɑ̃paɲ', 'ˈno |-tʁə-mɛ-ˈzɔ̃ |-də-kɑ̃-ˈpaɲ')
      expect(b.mesures).to eq([[0, 0], [1, 3], [4, 6]])
    end

    it 'ne change rien au vers classique' do
      stub_espeak('la porte qui se ferme en bas' => 'lapɔʁtkisəfɛʁmɑ̃ba')
      a = described_class.analyser_ligne('la porte qui se ferme en bas', mode: :classique)
      expect(a.mesures).to equal(a.mesures(equilibre: false))
    end
  end

  it 'ne met pas de temps sur un mot fonctionnel qui mène à son groupe (« il n’a pas »)' do
    a = analyse('il n’a pas convenu', 'ilnapakɔ̃vəny')
    expect(a.notation_temps).to eq('il-na-ˈpa |-kɔ̃-və-ˈny')
  end

  it 'ne met pas de temps sur un article, ni sur un schwa hors initiale' do
    a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
    expect(a.temps).not_to include(0, 2) # la, mə
  end
end
