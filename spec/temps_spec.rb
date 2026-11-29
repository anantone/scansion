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
    described_class.analyze_line(texte, mode: :contemporain)
  end

  it 'met un temps sur chaque accent de groupe' do
    a = analyse('et ce n’est pas un paradoxe', 'esənɛpazœ̃paʁadɔks')
    expect(a.beats).to include(*a.accents)
  end

  it 'alterne les temps de deux en deux, initiale de mot comprise (MA-tinée)' do
    a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
    expect(a.beats).to eq([1, 3, 5, 7])
    expect(a.render_temps).to eq("la-'mɛ /-mə-'ma /-ti-ˈne |-dɑ̃-ˈfɑ̃s")
  end

  it 'évite le heurt avant l’accent de groupe : DE-viens VIEUX' do
    a = analyse('Et puis tu deviens vieux', 'epyitydəvjɛ̃vjø')
    expect(a.beats).to eq([1, 3, 5])
    expect(a.render_temps).to eq("e-'pyi /-ty-'də /-vjɛ̃-ˈvjø") # ˌ sans temps : non marqué
  end

  it 'coupe la mesure après son temps, à l’intérieur du mot (souf / fles)' do
    a = analyse('s’arma de souffles courts', 'saʁmadəsuflkuʁ')
    expect(a.measures).to eq([[0, 1], [2, 3], [4, 5]])
    expect(a.render_temps).to eq("saʁ-ˈma |-də-'su /-flə-ˈkuʁ")
  end

  it 'ne met pas de temps sur un article, ni sur un schwa hors initiale' do
    a = analyse('la même matinée d’enfance', 'lamɛmmatinedɑ̃fɑ̃s')
    expect(a.beats).not_to include(0, 2) # la, mə
  end
end
