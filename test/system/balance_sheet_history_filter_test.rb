require "application_system_test_case"

class BalanceSheetHistoryFilterTest < ApplicationSystemTestCase
  setup do
    @balance_sheet = balance_sheets(:one)
    login_as users(:one)
    users(:one).balance_sheets.create!(
      account: accounts(:one),
      recorded_at: @balance_sheet.recorded_at - 1.month,
      assets_attributes: [ { name: "Savings", item_type: "liquid", amount: 1000 } ]
    )
  end

  test "permite aplicar y restablecer la fecha inicial del historial" do
    visit report_balance_sheet_path(@balance_sheet)
    assert_selector "#historicalLineChart"

    within "#balance-sheet-history" do
      fill_in "historical_start_date", with: @balance_sheet.recorded_at.to_date
      find("input[type='submit']").click
    end

    assert_no_selector "#historicalLineChart"
    assert_selector "#balance-sheet-history input[type='date'][value='#{@balance_sheet.recorded_at.to_date.iso8601}']"

    within "#balance-sheet-history" do
      find("a.btn-outline-secondary").click
    end

    assert_selector "#historicalLineChart"
    assert_selector "#balance-sheet-history input[type='date']:not([value])"
  end
end
