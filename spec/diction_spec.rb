# frozen_string_literal: true

require 'spec_helper'
require 'scansion/accents'

# Accents de diction (lib/scansion/diction.rb), à l'essai sous
# Scansion.avec_diction.
RSpec.describe Scansion::Accents, 'accents de diction' do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  let(:vers) { 'la même matinée dans la France entière' }

  before do
    stub_espeak(vers => 'lamɛmmatinedɑ̃lafʁɑ̃sɑ̃tjɛʁ',
                'passent lentement au-dessus de la ville' => 'paslɑ̃tmɑ̃odəsydəlavil',
                'la sociale démesurée' => 'lasosjaldemzyʁe',
                'nous attendions le printemps' => 'nuzatɑ̃djɔ̃ləpʁɛ̃tɑ̃',
                'les couches plus souvent, préparaient les' => 'lekuʃplysuvɑ̃pʁepaʁɛle',
                'les silences profonds' => 'lesilɑ̃spʁofɔ̃',
                'Lorsque je fus juré' => 'lɔʁskəʒəfyʒyʁe',
                'Tandis que la nuit tombe' => 'tɑ̃dikəlanyitɔ̃b')
  end

  def analyse(texte = vers, transcriptions: {})
    described_class.analyser_lignes([texte], mode: :contemporain, transcriptions: transcriptions).first
  end

  it 'hors de avec_diction, rien ne change : pas de diction, ˌ ignoré dans une lecture' do
    a = analyse
    expect(a.diction).to be_nil
    expect(a.notation_temps).to eq('la-mɛ-mə-ma-ti-ˈne |-dɑ̃-la-ˈfʁɑ̃s |-ɑ̃-ˈtjɛʁ')
    expect(Scansion.marques_lecture('la-ˌmɛ-mə')).to be_nil
  end

  it 'place un accent de diction dans un groupe long, sur l’initiale d’un mot' do
    a = Scansion.avec_diction { analyse }
    # groupe de 6 sans e final : deux accents de diction (.x.x..X)
    expect(a.notation_temps).to eq('la-ˌmɛ-mə-ˌma-ti-ˈne |-dɑ̃-la-ˈfʁɑ̃s |-ɑ̃-ˈtjɛʁ')
    expect(a.temps).to eq(a.accents) # pas un temps : les mesures restent celles des groupes
  end

  it 'à défaut d’initiale libre, prend la finale d’un mot (« au-des-SUS de la VILLE »)' do
    a = Scansion.avec_diction { analyse('passent lentement au-dessus de la ville') }
    expect(a.notation_temps).to end_with('o-də-ˌsy-də-la-ˈvil')
  end

  it 'compte la suite depuis l’accent précédent, e final du groupe d’avant compris' do
    a = Scansion.avec_diction { analyse('la sociale démesurée') }
    expect(a.notation_temps).to eq('la-so-ˈsja-lə |-ˌde-mə-zy-ˈʁe')
  end

  it 'coupe un groupe de 4 sans e final (SEUIL_DICTION_SANS_E), pas un groupe de 4 fini par un e' do
    a = Scansion.avec_diction { analyse('nous attendions le printemps') }
    expect(a.notation_temps).to eq('nu-ˌza-tɑ̃-ˈdjɔ̃ |-lə-pʁɛ̃-ˈtɑ̃')
    b = Scansion.avec_diction { analyse('les silences profonds') }
    expect(b.notation_temps).to eq('le-si-ˈlɑ̃-sə |-pʁo-ˈfɔ̃')
  end

  it 'en début de vers, préfère la 2e syllabe à la 1re (DECOTE_PREMIERE, POIDS_DEUXIEME)' do
    a = Scansion.avec_diction { analyse('Lorsque je fus juré') }
    expect(a.notation_temps).to eq('lɔʁ-ˌskə-ʒə-ˈfy |-ʒy-ˈʁe')
    b = Scansion.avec_diction { analyse('Tandis que la nuit tombe') }
    expect(b.notation_temps).to eq('tɑ̃-ˌdi-kə-la-nyi-ˈtɔ̃b')
  end

  it 'coupe les mesures fines aux accents de diction, pas les mesures des groupes' do
    a = Scansion.avec_diction { analyse('la sociale démesurée') }
    # le e de « sociale » reste avec son mot (3 avant, 4 après : règle 3.5 f)
    expect(Scansion::Rythme.signature_mesures(a)).to eq([4, 4])
    expect(Scansion::Rythme.signature_mesures(a, diction: true)).to eq([3, 2, 3]) # d'accent à accent
  end

  it 'laisse les mesures fines d’accent à accent quand le e reste avec son mot (règle 3.5 f)' do
    stub_espeak('il parle différemment' => 'ilpaʁldifeʁamɑ̃')
    lecture = 'il-ˈpaʁ-lə |-ˌdi-fe-ʁa-ˈmɑ̃'
    a = Scansion.avec_diction { analyse('il parle différemment', transcriptions: { 0 => lecture }) }
    expect(Scansion::Rythme.signature_mesures(a)).to eq([3, 4])
    expect(Scansion::Rythme.signature_mesures(a, diction: true)).to eq([2, 2, 3])
    expect(a.mesures(equilibre: false)).to eq([[0, 1], [2, 6]])
    expect(Scansion::Rythme.echos_diction(a)).to eq(0)
  end

  it 'une lecture marquée donne ses accents de diction, et l’accent de groupe reste automatique' do
    lecture = 'la-ˌmɛ-mə-ma-ti-ne |-dɑ̃-la-ˈfʁɑ̃s |-ɑ̃-ˈtjɛʁ'
    a = Scansion.avec_diction { analyse(transcriptions: { 0 => lecture }) }
    expect(a.notation_temps).to eq('la-ˌmɛ-mə-ma-ti-ˈne |-dɑ̃-la-ˈfʁɑ̃s |-ɑ̃-ˈtjɛʁ')
  end

  it 'un dernier groupe de mots fonctionnels marqué ˌ enjambe : pas d’accent de groupe dans le vers' do
    v = 'les couches plus souvent, préparaient les'
    a = Scansion.avec_diction { analyse(v, transcriptions: { 0 => 'le-ˈkuʃ |-ply-su-ˈvɑ̃ |-pʁe-pa-ˈʁɛ |-ˌle' }) }
    expect(a.notation_temps).to eq('le-ˈkuʃ |-ply-su-ˈvɑ̃ |-pʁe-pa-ˈʁɛ |-ˌle')
    expect([a.accents, a.diction]).to eq([[1, 4, 7], [8]])
    # sans ˌ, le groupe garde son accent
    b = Scansion.avec_diction { analyse(v, transcriptions: { 0 => 'le-ˈkuʃ |-ply-su-ˈvɑ̃ |-pʁe-pa-ˈʁɛ |-le' }) }
    expect(b.accents).to eq([1, 4, 7, 8])
  end

  it 'lit un ˈ hors de l’accent de son groupe (lecture d’avant l’essai) comme accent de diction' do
    lecture = 'la-ˈmɛ-mə-ma-ti-ˈne |-dɑ̃-la-ˈfʁɑ̃s |-ɑ̃-ˈtjɛʁ'
    a = Scansion.avec_diction { analyse(transcriptions: { 0 => lecture }) }
    expect(a.diction).to eq([1])
    expect(a.accents).to eq([5, 8, 10])
  end

  it 'garde les analyses avec et sans diction à part dans le cache partagé' do
    Scansion.cache_lignes = Scansion::CacheLignes.new(max: 100)
    sans = analyse
    avec = Scansion.avec_diction { analyse }
    expect([sans.diction, avec.diction]).to eq([nil, [1, 3]])
  ensure
    Scansion.cache_lignes = nil
  end
end
