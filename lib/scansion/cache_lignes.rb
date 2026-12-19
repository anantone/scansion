# frozen_string_literal: true

# Cache des scansions de lignes (Scansion.scander_ligne) partagé entre les
# appels, pour un processus qui analyse beaucoup de poèmes proches : un
# éditeur qui renvoie tout le poème à chaque frappe ne rescande que la ligne
# modifiée. Désactivé par défaut (Scansion.cache_lignes vaut nil : chaque
# analyse a son propre cache, comme avant).
#
#   Scansion.cache_lignes = Scansion::CacheLignes.new(max: 20_000)
#
# Borné (les entrées les moins récemment lues partent d'abord) et protégé
# par un verrou : plusieurs fils peuvent analyser en même temps. Les
# résultats y sont gelés en profondeur : un appelant qui voudrait en
# modifier un doit le copier (sinon FrozenError), pour qu'une analyse ne
# change jamais celle d'une autre.
module Scansion
  # Cache borné et partagé des Scansion::Resultat (voir l'en-tête).
  class CacheLignes
    attr_reader :max

    # @param max [Integer] nombre maximal d'entrées (au moins 1)
    def initialize(max:)
      raise ArgumentError, "max doit être un entier positif : #{max.inspect}" unless max.is_a?(Integer) && max.positive?

      @max = max
      @entrees = {}
      @verrou = Mutex.new
    end

    # @return [Scansion::Resultat, nil] le résultat, remis en tête (le plus récent)
    def [](cle)
      @verrou.synchronize do
        return nil unless @entrees.key?(cle)

        @entrees[cle] = @entrees.delete(cle)
      end
    end

    # Range +resultat+ gelé ; renvoie ce même objet.
    def []=(cle, resultat)
      CacheLignes.geler(resultat)
      @verrou.synchronize do
        @entrees.delete(cle)
        @entrees[cle] = resultat
        @entrees.shift while @entrees.size > @max
      end
    end

    def size = @verrou.synchronize { @entrees.size }

    def vider = @verrou.synchronize { @entrees.clear }

    # Gèle +objet+ et ce qu'il contient (Struct, Array, Hash, String). Une
    # chaîne non gelée est remplacée par une copie gelée : le texte d'un vers
    # est souvent celui de l'appelant, qui doit pouvoir le modifier encore.
    # @private
    def self.geler(objet)
      return objet if objet.frozen?

      fige = ->(v) { v.is_a?(String) ? -v : geler(v) }
      case objet
      when Struct then objet.each_pair { |m, v| objet[m] = fige.call(v) }
      when Array then objet.map!(&fige)
      when Hash then objet.transform_values!(&fige)
      end
      objet.freeze
    end
  end

  class << self
    # Cache partagé des scansions de lignes (Scansion::CacheLignes), ou nil
    # (défaut) : chaque analyse a alors son propre Hash.
    attr_accessor :cache_lignes

    # Le cache d'une analyse : celui qu'on lui passe, sinon le cache
    # partagé, sinon un Hash neuf.
    def cache_pour(cache) = cache || cache_lignes || {}
  end
end
