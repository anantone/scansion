# frozen_string_literal: true

require 'scansion'

# SCANSION_CACHE_LIGNES=1 : toute la suite avec un cache de lignes partagé
# (Scansion::CacheLignes), pour vérifier qu'il ne change aucun résultat et
# qu'aucun appelant ne modifie un résultat gelé. Vidé avant chaque exemple :
# des exemples simulent espeak avec des sorties différentes pour un même vers.
Scansion.cache_lignes = Scansion::CacheLignes.new(max: 100_000) if ENV['SCANSION_CACHE_LIGNES'] == '1'

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.disable_monkey_patching!
  config.before { Scansion.cache_lignes&.vider }
  config.order = :random
  Kernel.srand config.seed
end
