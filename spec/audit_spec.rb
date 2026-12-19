# frozen_string_literal: true

require 'spec_helper'

# Correctifs de l'audit du 2026-12-19 : un cas par défaut corrigé.
RSpec.describe Scansion do
  def stub_espeak(mapping)
    allow(described_class).to receive(:espeak) do |line|
      mapping.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
  end

  describe 'e caduc par occurrence (1.2 b)' do
    it 'un mot répété garde sa propre règle : pas de e devant la virgule' do
      stub_espeak('La porte claque, la porte, rien' => 'lapɔʁtklaklapɔʁtʁiɛ̃')
      r = described_class.traiter_ligne('La porte claque, la porte, rien', mode: :contemporain)
      expect(r.phones).to eq('la-pɔʁ-tə-klak-la-pɔʁt-ʁjɛ̃')
    end

    it '« t’ » élidé n’est pas le t euphonique (géminée : e compté ; pause : e muet)' do
      stub_espeak('Tu t’agites t’agites encore' => 'tytaʒittaʒitzɑ̃kɔʁ', 'Je chante, t’entends ?' => 'ʒəʃɑ̃ttɑ̃tɑ̃',
                  'Aime-t-il encore' => 'ɛmtilɑ̃kɔʁ')
      expect(described_class.traiter_ligne('Tu t’agites t’agites encore', mode: :contemporain).phones)
        .to eq('ty-ta-ʒi-tə-ta-ʒi-tə-zɑ̃-kɔʁ')
      expect(described_class.traiter_ligne('Je chante, t’entends ?',
                                           mode: :contemporain).phones).to eq('ʒə-ʃɑ̃t-tɑ̃-tɑ̃')
      expect(described_class.traiter_ligne('Aime-t-il encore', mode: :contemporain).phones).to eq('ɛm-til-ɑ̃-kɔʁ')
    end

    it 'un nom en -ya n’est pas le marqueur « ya » (Maya une crise, comme Lola une crise)' do
      stub_espeak('Je vois Maya une crise' => 'ʒəvwamɛjaynkʁiz', 'Je vois Lola une crise' => 'ʒəvwalolaynkʁiz')
      expect(described_class.traiter_ligne('Je vois Lola une crise', mode: :contemporain).phones)
        .to eq('ʒə-vwa-lo-la-y-nə-kʁiz')
      expect(described_class.traiter_ligne('Je vois Maya une crise', mode: :contemporain).phones)
        .to end_with('y-nə-kʁiz')
    end
  end

  describe 'tirage 3.2 par occurrence' do
    it 'ne compte pas le e d’une occurrence suivie d’une pause' do
      poeme = ['Le soir descend sur la colline', 'Le vent se lève sur la mer', 'La porte, rien, la porte bat',
               'Et les oiseaux quittent la plaine', 'La lune monte sur les toits']
      stub_espeak('Le soir descend sur la colline' => 'ləswaʁdɛsɑ̃syʁlakɔlin',
                  'Le vent se lève sur la mer' => 'ləvɑ̃səlɛvsyʁlamɛʁ',
                  'La porte, rien, la porte bat' => 'lapɔʁtʁiɛ̃lapɔʁtba',
                  'Et les oiseaux quittent la plaine' => 'elezwazokitlaplɛn',
                  'La lune monte sur les toits' => 'lalynmɔ̃tsyʁletwa')
      a = Scansion::Accents.analyser_lignes(poeme, mode: :contemporain)[2]
      expect(a.notation_temps).to start_with('la-ˈpɔʁt |')
    end
  end

  describe 'h aspiré après -que / -gue (1.8)' do
    it 'le u de -que/-gue n’est pas une voyelle : le e se dit' do
      stub_espeak('Une barque hardie au large' => 'ynbaʁkaʁdiolaʁʒ', 'Il ne voit que hasard' => 'ilnəvwakəazaʁ')
      expect(described_class.traiter_ligne('Une barque hardie au large', mode: :classique).phones)
        .to eq('y-nə-baʁ-kə-aʁ-di-o-laʁʒ')
      expect(described_class.traiter_ligne('Il ne voit que hasard',
                                           mode: :classique).phones).to eq('il-nə-vwa-kə-a-zaʁ')
    end
  end

  describe 'où, goût devant une voyelle (DIGRAPHE_UN_PHONEME)' do
    it 'le ù, le û ne prennent pas la voyelle du mot suivant' do
      stub_espeak('Le jardin où il dort' => 'ləʒaʁdɛ̃uildɔʁ', 'où elle dort' => 'uɛldɔʁ',
                  'Le goût amer du soir' => 'ləguamedyswaʁ')
      expect(described_class.traiter_ligne('Le jardin où il dort', mode: :contemporain).phones)
        .to eq('lə-ʒaʁ-dɛ̃-u-il-dɔʁ')
      expect(described_class.traiter_ligne('où elle dort', mode: :contemporain).phones).to eq('u-ɛl-dɔʁ')
      r = described_class.traiter_ligne('Le goût amer du soir', mode: :contemporain)
      expect(r.etendues_mots.map { |e| [e[:mot], e[:debut], e[:fin]] })
        .to include(['goût', 1, 1], ['amer', 2, 3])
    end
  end

  describe '« ou » glide devant la voyelle du mot suivant' do
    it 'ils jouent avec -> ʒu-a-vɛk (espeak-ng : ʒwavɛk)' do
      stub_espeak('Ils jouent avec le feu' => 'ilʒwavɛkləfø')
      expect(described_class.traiter_ligne('Ils jouent avec le feu', mode: :contemporain).phones)
        .to eq('il-ʒu-a-vɛk-lə-fø')
    end
  end

  describe 'tirets et apostrophes seuls' do
    it 'un tiret seul ferme le groupe ; une apostrophe seule n’est pas un mot' do
      stub_espeak('Viens - que la nuit tombe' => 'vjɛ̃kəlanyitɔ̃b', 'Ami, ’' => 'ami')
      a = Scansion::Accents.analyser_lignes(['Viens - que la nuit tombe'], mode: :contemporain).first
      expect(a.notation_temps).to eq('ˈvjɛ̃ |-kə-la-nyi-ˈtɔ̃b') # comme « Viens, que »
      b = Scansion::Accents.analyser_lignes(['Ami, ’'], mode: :contemporain).first
      expect(b.groupes.size).to eq(1)
    end
  end

  describe 'h aspiré, radicaux ajoutés' do
    it 'hagard, haleter, hâle, hère, houx, herse… ; pas les h muets voisins' do
      %w[hagarde haletant halète hâlé hère houx herse hampe hallier hongrois harcèle haché hure hussard henné]
        .each { |w| expect(described_class.h_aspiré?(w)).to be(true), w }
      %w[haleine héroïne hallucination hilare homme hiver habit hélas].each do |w|
        expect(described_class.h_aspiré?(w)).to be(false), w
      end
    end
  end

  describe 'guillemets' do
    it '“ ” et ‹ › ferment le groupe comme « »' do
      stub_espeak('Il dit “oui” et part' => 'ilditwiepaʁ', 'Il dit ‹oui› et part' => 'ilditwiepaʁ',
                  'Il dit « oui » et part' => 'ilditwiepaʁ')
      lire = ->(l) { Scansion::Accents.analyser_lignes([l], mode: :contemporain).first.notation_temps }
      attendu = lire.call('Il dit « oui » et part')
      expect(lire.call('Il dit “oui” et part')).to eq(attendu)
      expect(lire.call('Il dit ‹oui› et part')).to eq(attendu)
    end
  end

  describe 'Classique.metre_du_contexte' do
    it 'ôte le vers lui-même, même après une ligne vide de la fenêtre' do
      expect(Scansion::Classique.metre_du_contexte([8, 8, nil, 8, 8, 7, 8, 8, 9, 9, 8], 5)).to eq(8)
      expect(Scansion::Classique.metre_du_contexte([8, 8, 8, 8, 7, 8, 8, 9, 9, 8], 4)).to eq(8)
    end
  end

  describe 'Nombres, ordinaux' do
    it 'trois garde son s ; cent(s), vingt(s) le perdent' do
      n = Scansion::Nombres
      expect([3, 23, 103, 200, 80, 4, 1000].map { |x| n.en_lettres(x, 'e') })
        .to eq(['troisième', 'vingt-troisième', 'cent troisième', 'deux centième', 'quatre-vingtième',
                'quatrième', 'millième'])
    end
  end

  describe 'cache partagé' do
    it 'ne gèle pas les chaînes de l’appelant' do
      stub_espeak('Au coin du feu, dans la langueur des rêveries!' => 'okwɛ̃dyfødɑ̃lalɑ̃gœʁdeʁɛvəʁi')
      avant = described_class.cache_lignes
      described_class.cache_lignes = Scansion::CacheLignes.new(max: 100)
      ligne = +'Au coin du feu, dans la langueur des rêveries!'
      a = Scansion::Accents.analyser_lignes([ligne], mode: :classique).first
      expect(ligne).not_to be_frozen
      expect(a).to be_frozen
      expect(a.texte).to eq(ligne)
    ensure
      described_class.cache_lignes = avant
    end
  end
end
