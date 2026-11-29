module TimeHelpers

  # "12.345" (seconds, as aubio writes onset times) -> 12345.0 milliseconds.
  def sec_dot_milli_to_milli(sec_dot_milli)
    unless /\A\d+\.\d+\z/.match?(sec_dot_milli.to_s)
      raise ArgumentError, "Bad second dot millisecond format: #{sec_dot_milli.inspect}"
    end

    (sec_dot_milli.to_f * 1000.0).round(5)
  end

end
