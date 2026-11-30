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

  it 'ne met pas de temps sur un mot fonctionnel qui mène à son groupe (« il n’a pas »)' do
    a = analyse('il n’a pas convenu', 'ilnapakɔ̃vəny')
    expect(a.notation_temps).to eq('il-na-ˈpa |-kɔ̃-və-ˈny')
  end

  it 'ne met pas de temps sur un article, ni sur un schwa hors initiale' do
    a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
    expect(a.temps).not_to include(0, 2) # la, mə
  end
end
