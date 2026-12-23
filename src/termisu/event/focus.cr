# Reported when the terminal gains or loses focus with focus tracking enabled.
struct Termisu::Event::Focus
  getter? focused : Bool

  def initialize(@focused : Bool)
  end
end
