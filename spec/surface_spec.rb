# frozen_string_literal: true

require 'spec_helper'

# Surface publique de scansion, épinglée. Une méthode de module publique est :
# - de l’API (+api+) : documentée dans le README, appelée par claudel ou par
#   l’atelier ;
# - un outil (+labo+) : appelée par des scripts d’évaluation hors du gem ;
# - interne (+internes+) : elle doit rester appelable d’un module du gem à
#   l’autre, ou depuis les specs, mais la documentation la cache (@private).
# Tout le reste est privé (private_class_method en fin de module). Une
# méthode publique ajoutée fait échouer ce spec : la rendre privée, ou la
# ranger ici en connaissance de cause.
surface = {
  Scansion => {
    api: %i[avec_diction avec_nombres cache_lignes cache_lignes= detecter_mode diction? espeak lancer phones_de
            traiter_ligne traiter_lignes],
    labo: %i[cache_pour detecter_mode_depuis liaison_initiale? mots_de normaliser_entree premiere_passe
             scander_ligne],
    internes: %i[avec_liaison_initiale liaisons_de_vers
                 calculer_scansion changements_de_langue compter_syllabes consonne_attendue cr_e_prononce?
                 e_final_avant_voyelle? e_final_elidable? elide_devant? entree_espeak espeak_brut
                 finale_e_muet? finale_ent? finale_muette_depuis? glide_y? h_aspiré? initiale_vocalique?
                 lettre_voyelle? lettres_ordinaires marquer_syllabes marques_lecture marques_pause
                 marques_trait_union masque
                 mots_et_positions nettoyer_ipa phonemizer_gem pluriel_e_muet? pluriel_es_contemporain?
                 re_e_garde_devant? re_prononce? reecrire_th relectures resultat_impose schwa_stable?
                 segments titre_romain? transposer_etendues u_dierese_ciblee? y_scindable?]
  },
  Scansion::Accents => {
    api: %i[analyser_ligne analyser_lignes],
    labo: %i[analyser_resultat],
    internes: %i[accents_mots frontiere_avant?]
  },
  Scansion::Rythme => {
    api: %i[score signature_mesures echos_diction],
    labo: %i[signature],
    internes: %i[attraction_accent indices_apres_marqueur score_de]
  },
  Scansion::Classique => {
    labo: %i[cle_rime],
    internes: %i[candidats_elision cible_de_position cibles_du_schema corriger_cibles detecter_mode
                 ligne_auto metre_dominant metre_du_contexte mots_candidats_plus_un schema_periodique
                 tirer_vers_metre]
  },
  Scansion::Nombres => {
    api: %i[lecture],
    internes: %i[cardinal en_lettres occurrences]
  },
  Scansion::ECaduc => {
    internes: %i[appliquer]
  },
  Scansion::Graphies => {
    internes: %i[de_ligne positions_lettres]
  },
  Scansion::CacheLignes => {
    internes: %i[geler]
  }
}.freeze

RSpec.describe 'surface publique' do
  surface.each do |mod, rangs|
    it "#{mod.name} : #{rangs.values.sum(&:size)} méthodes de module publiques, pas une de plus" do
      expect(mod.singleton_methods(false).sort).to eq(rangs.values.flatten.sort)
    end
  end

  it 'l’API répond, et une méthode interne privée ne répond plus de l’extérieur' do
    expect(Scansion).to respond_to(:traiter_lignes, :traiter_ligne, :detecter_mode, :avec_nombres, :phones_de, :lancer)
    expect(Scansion::Accents).to respond_to(:analyser_lignes, :analyser_ligne)
    expect(Scansion).not_to respond_to(:aligner_ligne)
    expect { Scansion::Nombres.centaines(120) }.to raise_error(NoMethodError, /private method/)
  end
end
