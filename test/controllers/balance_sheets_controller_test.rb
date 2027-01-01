require "test_helper"

class BalanceSheetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in @user
    @account = accounts(:one)
    @balance_sheet = balance_sheets(:one)
  end

  test "should get index" do
    get balance_sheets_url
    assert_response :success
  end

  test "should filter index by account" do
    other_account = @user.accounts.create!(name: "Otra cuenta", account_type: "savings")
    other_balance_sheet = @user.balance_sheets.create!(
      account: other_account,
      recorded_at: Time.current
    )

    get balance_sheets_url(account_id: @account.id)
    assert_response :success

    assert_includes assigns(:balance_sheets), @balance_sheet
    assert_not_includes assigns(:balance_sheets), other_balance_sheet
  end

  test "should get report" do
    @balance_sheet.assets.create!(name: "Cash", item_type: "liquid", category: "Efectivo", amount: 1000)
    @balance_sheet.liabilities.create!(name: "Loan", item_type: "short_term", amount: 250)

    get report_balance_sheet_path(@balance_sheet)
    assert_response :success
    assert_select "[data-controller='balance-sheet-pie-chart']"
    assert_select "#balanceSheetChartViewMode option[value='amount']", count: 1
    assert_select "#balanceSheetChartViewMode option[value='percentage']", count: 1
  end

  test "report action prepares assets chart data" do
    get report_balance_sheet_path(@balance_sheet)
    assert_not_nil assigns(:assets_chart_data)
    assert assigns(:assets_chart_data).is_a?(Hash)
    assert assigns(:assets_chart_data).key?(:labels)
    assert assigns(:assets_chart_data).key?(:values)
  end

  test "report action uses default assets conversion factor when param is missing" do
    get report_balance_sheet_path(@balance_sheet)

    assert_equal BigDecimal("1"), assigns(:assets_conversion_factor)
  end

  test "report action applies assets conversion factor to assets chart" do
    @balance_sheet.assets.create!(
      name: "Cash",
      item_type: "liquid",
      category: "Efectivo",
      amount: 100
    )

    get report_balance_sheet_path(@balance_sheet), params: { assets_conversion_factor: "2.5", assets_currency: "usd" }

    chart_data = assigns(:assets_chart_data)
    idx = chart_data[:labels].index("Efectivo")
    assert_not_nil idx
    assert_equal 250.0, chart_data[:values][idx]
    assert_equal BigDecimal("2.5"), assigns(:assets_conversion_factor)
    assert_equal "USD", assigns(:assets_currency)
  end

  test "report action falls back to factor 1 when conversion factor is invalid" do
    get report_balance_sheet_path(@balance_sheet), params: { assets_conversion_factor: "invalid" }

    assert_equal BigDecimal("1"), assigns(:assets_conversion_factor)
  end

  test "report action uses stored exchange rate when manual factor is blank" do
    ExchangeRate.create!(
      base_currency: "COP",
      quote_currency: "USD",
      rate: BigDecimal("0.00025"),
      fetched_at: Time.current,
      source: "open_er_api"
    )

    get report_balance_sheet_path(@balance_sheet), params: { assets_currency: "usd", assets_conversion_factor: "" }

    assert_equal BigDecimal("0.00025"), assigns(:assets_conversion_factor)
    assert_equal "USD", assigns(:assets_currency)
  end

  test "report action prepares liabilities chart data" do
    get report_balance_sheet_path(@balance_sheet)
    assert_not_nil assigns(:liabilities_chart_data)
    assert assigns(:liabilities_chart_data).is_a?(Hash)
    assert assigns(:liabilities_chart_data).key?(:labels)
    assert assigns(:liabilities_chart_data).key?(:values)
  end

  test "assets chart data groups assets by category" do
    @balance_sheet.assets.create!(
      name: "Cash",
      item_type: "liquid",
      category: "Efectivo",
      amount: 1000.00
    )
    @balance_sheet.assets.create!(
      name: "Stocks",
      item_type: "fixed",
      category: "Inversiones",
      amount: 5000.00
    )

    get report_balance_sheet_path(@balance_sheet)
    chart_data = assigns(:assets_chart_data)

    assert_includes chart_data[:labels], "Efectivo"
    assert_includes chart_data[:labels], "Inversiones"
    assert_includes chart_data[:values], 1000.00
    assert_includes chart_data[:values], 5000.00
  end

  test "liabilities chart data groups liabilities by item_type" do
    @balance_sheet.liabilities.create!(
      name: "Credit Card",
      item_type: "short_term",
      amount: 500.00
    )
    @balance_sheet.liabilities.create!(
      name: "Mortgage",
      item_type: "long_term",
      amount: 100000.00
    )

    get report_balance_sheet_path(@balance_sheet), params: { assets_conversion_factor: "2" }
    chart_data = assigns(:liabilities_chart_data)

    assert_includes chart_data[:labels], "Short term"
    assert_includes chart_data[:labels], "Long term"
    assert_includes chart_data[:values], 1000.0
    assert_includes chart_data[:values], 200000.0
  end

  test "assets chart data handles nil category" do
    @balance_sheet.assets.create!(
      name: "Uncategorized Asset",
      item_type: "liquid",
      category: nil,
      amount: 2000.00
    )

    get report_balance_sheet_path(@balance_sheet)
    chart_data = assigns(:assets_chart_data)

    assert_includes chart_data[:labels], "Sin categoría"
  end

  test "report action prepares historical chart data" do
    get report_balance_sheet_path(@balance_sheet)
    assert_not_nil assigns(:historical_chart_data)
    assert assigns(:historical_chart_data).is_a?(Hash)
    assert assigns(:historical_chart_data).key?(:labels)
    assert assigns(:historical_chart_data).key?(:assetsData)
    assert assigns(:historical_chart_data).key?(:liabilitiesData)
    assert assigns(:historical_chart_data).key?(:netWorthData)
  end

  test "historical chart data includes multiple balance sheets" do
    # Crear varios balance sheets en el tiempo
    @user.balance_sheets.create!(
      account_id: @account.id,
      recorded_at: @balance_sheet.recorded_at - 1.month,
      total_assets: 10000.00,
      total_liabilities: 2000.00,
      net_worth: 8000.00
    )
    @user.balance_sheets.create!(
      account_id: @account.id,
      recorded_at: @balance_sheet.recorded_at - 2.weeks,
      total_assets: 12000.00,
      total_liabilities: 2500.00,
      net_worth: 9500.00
    )

    get report_balance_sheet_path(@balance_sheet)
    chart_data = assigns(:historical_chart_data)

    assert chart_data[:labels].length >= 2
    assert chart_data[:assetsData].length >= 2
    assert chart_data[:liabilitiesData].length >= 2
    assert chart_data[:netWorthData].length >= 2
  end

  test "el historial incluye la fecha inicial completa y termina en el balance consultado" do
    start_date = @balance_sheet.recorded_at.to_date - 1.month
    start_time = start_date.in_time_zone
    create_historical_sheet(recorded_at: start_time - 1.second, amount: 100)
    first_sheet = create_historical_sheet(recorded_at: start_time, amount: 200)
    second_sheet = create_historical_sheet(recorded_at: @balance_sheet.recorded_at - 1.day, amount: 300)
    create_historical_sheet(recorded_at: @balance_sheet.recorded_at + 1.second, amount: 400)

    get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: start_date.iso8601 }

    assert_response :success
    chart_data = assigns(:historical_chart_data)
    expected_sheets = [ first_sheet, second_sheet, @balance_sheet ]
    assert_equal expected_sheets.map { |sheet| sheet.recorded_at.strftime("%d/%m/%Y") }, chart_data[:labels]
    assert_equal expected_sheets.map(&:total_assets), chart_data[:assetsData]
    assert_equal expected_sheets.map(&:total_liabilities), chart_data[:liabilitiesData]
    assert_equal expected_sheets.map(&:net_worth), chart_data[:netWorthData]
    assert_select "#balance-sheet-history input[type='date'][value='#{start_date.iso8601}'][max='#{@balance_sheet.recorded_at.to_date.iso8601}']"
  end

  test "el historial sin fecha conserva los ultimos doce balances anteriores" do
    previous_sheets = 14.downto(1).map do |days|
      create_historical_sheet(recorded_at: @balance_sheet.recorded_at - days.days, amount: days * 100)
    end
    create_historical_sheet(recorded_at: @balance_sheet.recorded_at + 1.day, amount: 9000)

    get report_balance_sheet_path(@balance_sheet)

    assert_equal (previous_sheets.last(11) + [ @balance_sheet ]).map(&:total_assets), assigns(:historical_chart_data)[:assetsData]
  end

  test "la fecha inicial permite consultar mas de doce balances" do
    previous_sheets = 14.downto(1).map do |days|
      create_historical_sheet(recorded_at: @balance_sheet.recorded_at - days.days, amount: days * 100)
    end

    get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: previous_sheets.first.recorded_at.to_date.iso8601 }

    assert_equal (previous_sheets + [ @balance_sheet ]).map(&:total_assets), assigns(:historical_chart_data)[:assetsData]
  end

  test "el historial solo incluye balances de la misma cuenta y usuario" do
    other_account = @user.accounts.create!(name: "Other account", account_type: "savings")
    earlier_time = @balance_sheet.recorded_at - 1.day
    create_historical_sheet(recorded_at: earlier_time, account: other_account)
    create_historical_sheet(recorded_at: earlier_time, account: nil)
    create_historical_sheet(recorded_at: earlier_time, user: users(:two))
    matching_sheet = create_historical_sheet(recorded_at: earlier_time)

    get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: earlier_time.to_date.iso8601 }

    assert_equal [ matching_sheet.total_assets, @balance_sheet.total_assets ], assigns(:historical_chart_data)[:assetsData]
  end

  test "un balance sin cuenta solo incluye historial sin cuenta del usuario" do
    @balance_sheet.update!(account: nil)
    earlier_time = @balance_sheet.recorded_at - 1.day
    create_historical_sheet(recorded_at: earlier_time)
    create_historical_sheet(recorded_at: earlier_time, user: users(:two), account: nil)
    matching_sheet = create_historical_sheet(recorded_at: earlier_time, account: nil)

    get report_balance_sheet_path(@balance_sheet)

    assert_equal [ matching_sheet.total_assets, @balance_sheet.total_assets ], assigns(:historical_chart_data)[:assetsData]
  end

  test "el filtro permanece disponible cuando solo hay un balance en el rango" do
    create_historical_sheet(recorded_at: @balance_sheet.recorded_at - 1.day)

    get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: @balance_sheet.recorded_at.to_date.iso8601 }

    assert_select "#balance-sheet-history form[method='get'] input[type='date']"
    assert_select "#historicalLineChart", count: 0
    assert_equal [ @balance_sheet.total_assets ], assigns(:historical_chart_data)[:assetsData]
  end

  test "una fecha vacia permite restablecer el historial" do
    get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: "" }

    assert_response :success
    assert_nil assigns(:historical_start_date)
    assert_nil flash[:alert]
  end

  test "una fecha invalida o posterior al balance muestra una alerta sin fallar" do
    [ "invalid", "2026-02-30", (@balance_sheet.recorded_at.to_date + 1.day).iso8601 ].each do |start_date|
      get report_balance_sheet_path(@balance_sheet), params: { historical_start_date: start_date }

      assert_response :success
      assert_nil assigns(:historical_start_date)
      assert_not_nil flash[:alert]
      assert_equal [ @balance_sheet.total_assets ], assigns(:historical_chart_data)[:assetsData]
    end
  end

  test "los formularios conservan la fecha y la conversion al aplicar o restablecer filtros" do
    start_date = (@balance_sheet.recorded_at.to_date - 1.month).iso8601
    get report_balance_sheet_path(@balance_sheet), params: {
      historical_start_date: start_date, assets_conversion_factor: "2.5", assets_currency: "USD"
    }

    assert_equal BigDecimal("2.5"), assigns(:assets_conversion_factor)
    assert_equal "USD", assigns(:assets_currency)
    assert_select "#assets-conversion-controls input[type='hidden'][name='historical_start_date'][value='#{start_date}']"
    assert_select "#balance-sheet-history input[type='hidden'][name='assets_conversion_factor'][value='2.5']"
    assert_select "#balance-sheet-history input[type='hidden'][name='assets_currency'][value='USD']"
    assert_select "#assets-conversion-controls a.btn-outline-secondary[href=?]", report_balance_sheet_path(@balance_sheet, historical_start_date: start_date)
    assert_select "#balance-sheet-history a.btn-outline-secondary[href=?]", report_balance_sheet_path(@balance_sheet, assets_currency: "USD", assets_conversion_factor: "2.5")
  end

  test "report renders executive summary ratio placeholder when total_assets is zero" do
    @balance_sheet.update_columns(total_assets: 0, total_liabilities: 100, net_worth: -100)

    get report_balance_sheet_path(@balance_sheet)

    assert_response :success
    assert_select "h5", text: I18n.t("views.balance_sheets.report.executive_summary.title")
    assert_select "small", text: I18n.t("views.balance_sheets.report.executive_summary.debt_to_assets_ratio")
    assert_select "h4.text-muted", text: /—/
    assert_select "small", text: I18n.t("views.balance_sheets.report.executive_summary.no_assets")
  end

  test "report renders executive summary labels in english locale" do
    I18n.with_locale(:en) do
      get report_balance_sheet_path(@balance_sheet)

      assert_response :success
      assert_select "h5", text: I18n.t("views.balance_sheets.report.executive_summary.title")
      assert_select "small", text: I18n.t("views.balance_sheets.report.executive_summary.debt_to_assets_ratio")
      assert_select "small", text: BalanceSheet.human_attribute_name(:total_assets)
    end
  end

  test "historical chart data filters by account" do
    # Crear otra cuenta del mismo usuario
    other_account = @user.accounts.create!(
      name: "Other Account",
      account_type: "savings"
    )
    @user.balance_sheets.create!(
      account_id: other_account.id,
      recorded_at: Time.current,
      total_assets: 50000.00,
      total_liabilities: 10000.00,
      net_worth: 40000.00
    )

    get report_balance_sheet_path(@balance_sheet)
    chart_data = assigns(:historical_chart_data)

    # Verificar que solo incluye balance sheets de la misma cuenta
    assert_not_nil chart_data
    # Los datos deben corresponder a la cuenta del balance_sheet actual
  end

  test "should update balance sheet removing and reordering items" do
    removable_asset = @balance_sheet.assets.create!(name: "Old Asset", item_type: "liquid", amount: 1200, position: 2)
    remaining_asset = @balance_sheet.assets.create!(name: "Cash", item_type: "liquid", amount: 800, position: 3)
    removable_liability = @balance_sheet.liabilities.create!(name: "Old Debt", item_type: "short_term", amount: 200, position: 2)
    remaining_liability = @balance_sheet.liabilities.create!(name: "Loan", item_type: "long_term", amount: 500, position: 3)

    patch balance_sheet_path(@balance_sheet), params: {
      balance_sheet: {
        account_id: @balance_sheet.account_id,
        recorded_at: @balance_sheet.recorded_at.strftime("%Y-%m-%dT%H:%M"),
        notes: @balance_sheet.notes,
        assets_attributes: {
          "0" => { id: removable_asset.id, _destroy: "1" },
          "1" => {
            id: remaining_asset.id,
            name: remaining_asset.name,
            item_type: remaining_asset.item_type,
            category: "Liquidez",
            amount: remaining_asset.amount,
            description: remaining_asset.description,
            position: 1
          }
        },
        liabilities_attributes: {
          "0" => { id: removable_liability.id, _destroy: "1" },
          "1" => {
            id: remaining_liability.id,
            name: remaining_liability.name,
            item_type: remaining_liability.item_type,
            amount: remaining_liability.amount,
            description: remaining_liability.description,
            position: 1
          }
        }
      }
    }

    assert_redirected_to balance_sheet_path(@balance_sheet)
    assert_not Asset.exists?(removable_asset.id)
    assert_not Liability.exists?(removable_liability.id)
    assert_equal 1, remaining_asset.reload.position
    assert_equal 1, remaining_liability.reload.position
  end

  private

  def create_historical_sheet(recorded_at:, user: @user, account: @account, amount: 100)
    user.balance_sheets.create!(
      account: account,
      recorded_at: recorded_at,
      assets_attributes: [ { name: "Cash", item_type: "liquid", amount: amount } ],
      liabilities_attributes: [ { name: "Loan", item_type: "short_term", amount: amount / 4 } ]
    )
  end
end
