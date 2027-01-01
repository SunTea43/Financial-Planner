module ChromeStorageReset
  def reset!
    return unless @browser

    switch_to_window(window_handles.first)
    window_handles.drop(1).each { |handle| close_window(handle) }

    # Chrome 158+ rechaza el origen "*" de Capybara 3.40; usar su limpieza estándar.
    Capybara::Selenium::Driver.instance_method(:reset!).bind_call(self)
  end
end

if Gem.loaded_specs.fetch("capybara").version == Gem::Version.new("3.40.0")
  Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageReset)
end
