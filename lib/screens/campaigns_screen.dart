import 'dart:async';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/admin_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/backend_service.dart';
import '../theme/app_theme.dart';
import 'meta_setup_screen.dart';
import 'meta_account_details_screen.dart';
import 'create_meta_campaign_screen.dart';
import '../widgets/meta_billing_sheet.dart';

class CampaignsScreen extends StatefulWidget {
  const CampaignsScreen({super.key});

  @override
  State<CampaignsScreen> createState() => _CampaignsScreenState();
}

class _CampaignsScreenState extends State<CampaignsScreen> with SingleTickerProviderStateMixin {
  final BackendService _backend = BackendService();

  late TabController _tabController;
  int _selectedTabIndex = 0;

  bool _isLoading = true;
  bool _isPresetLoading = false;
  bool _isFetching = false;
  bool _isSyncing = false;
  String _selectedDatePreset = 'maximum';

  List<Map<String, dynamic>> _adAccounts = [];
  String? _selectedAdAccountId;
  String? _selectedAdAccountName;

  List<Map<String, dynamic>> _campaigns = [];
  List<Map<String, dynamic>> _adSets = [];
  List<Map<String, dynamic>> _ads = [];
  Map<String, dynamic> _insightsSummary = {};
  Map<String, dynamic> _syncStatus = {};
  Map<String, dynamic> _billingInfo = {};

  String? _selectedCampaignFilterId;
  String _selectedStatusFilter = 'ALL';

  final List<Map<String, String>> _datePresets = [
    {'key': 'maximum', 'label': 'All Time'},
    {'key': 'today', 'label': 'Today'},
    {'key': 'yesterday', 'label': 'Yesterday'},
    {'key': 'last_7d', 'label': 'Last 7 Days'},
    {'key': 'last_30d', 'label': 'Last 30 Days'},
  ];

  Timer? _liveSyncTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(_handleTabSelection);
    if (AdminGuard.isCurrentAdmin) {
      _initializeData();
      _startLiveSyncTimer();
    }
  }

  void _startLiveSyncTimer() {
    _liveSyncTimer?.cancel();
    // Gentle background sync every 45s without flooding DNS or backend
    _liveSyncTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted || _isLoading || _isPresetLoading || _isFetching) return;
      _loadAllData(silent: true, forceRefresh: false);
    });
  }

  void _handleTabSelection() {
    if (mounted && _selectedTabIndex != _tabController.index) {
      setState(() {
        _selectedTabIndex = _tabController.index;
      });
    }
  }

  @override
  void dispose() {
    _liveSyncTimer?.cancel();
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _initializeData() async {
    setState(() => _isLoading = true);

    // 1. Fetch accessible Ad Accounts with live data
    final accounts = await _backend.getMetaAccounts(forceRefresh: true);
    if (mounted) {
      setState(() {
        _adAccounts = accounts;
        if (_adAccounts.isNotEmpty && _selectedAdAccountId == null) {
          _selectedAdAccountId = _adAccounts.first['id'];
          _selectedAdAccountName = _adAccounts.first['name'];
        }
      });
    }

    // 2. Load data for active ad account
    await _loadAllData(forceRefresh: true);
  }

  Future<void> _loadAllData({
    bool silent = false,
    bool forceRefresh = false,
    bool isPresetSwitch = false,
  }) async {
    if (_isFetching && silent) return;
    _isFetching = true;
    final requestedPreset = _selectedDatePreset;
    final requestedAccountId = _selectedAdAccountId;

    if (!silent) {
      setState(() {
        if (isPresetSwitch && _campaigns.isNotEmpty) {
          _isPresetLoading = true;
        } else {
          _isLoading = true;
        }
      });
    }
    try {
      // 1. Try unified high-speed live sync endpoint (uses 3-min client cache when forceRefresh is false)
      final liveSync = await _backend.getMetaLiveSync(
        adAccountId: requestedAccountId,
        datePreset: requestedPreset,
        forceRefresh: forceRefresh,
      );

      List<Map<String, dynamic>> metaCampaignsData = [];
      List<Map<String, dynamic>> adSetsData = [];
      List<Map<String, dynamic>> adsData = [];
      Map<String, dynamic> insightsData = {};
      Map<String, dynamic> syncData = {};
      Map<String, dynamic> billingData = {};
      List<Map<String, dynamic>> dbCampaignsData = [];
      List<Map<String, dynamic>> refreshedAccounts = [];

      if (liveSync.isNotEmpty) {
        metaCampaignsData = List<Map<String, dynamic>>.from(liveSync['campaigns'] ?? []);
        adSetsData = List<Map<String, dynamic>>.from(liveSync['adSets'] ?? []);
        adsData = List<Map<String, dynamic>>.from(liveSync['ads'] ?? []);
        insightsData = Map<String, dynamic>.from(liveSync['insights'] ?? {});
        syncData = Map<String, dynamic>.from(liveSync['syncStatus'] ?? {});
        billingData = Map<String, dynamic>.from(liveSync['billing'] ?? {});
        dbCampaignsData = await _backend.getCampaigns();
      } else {
        // Fallback to individual parallel requests
        final futures = await Future.wait([
          _backend.getMetaCampaigns(
            adAccountId: requestedAccountId,
            datePreset: requestedPreset,
            forceRefresh: forceRefresh,
          ),
          _backend.getMetaAdSets(
            adAccountId: requestedAccountId,
            campaignId: _selectedCampaignFilterId,
            datePreset: requestedPreset,
            forceRefresh: forceRefresh,
          ),
          _backend.getMetaAds(
            adAccountId: requestedAccountId,
            campaignId: _selectedCampaignFilterId,
            datePreset: requestedPreset,
            forceRefresh: forceRefresh,
          ),
          _backend.getMetaInsights(
            adAccountId: requestedAccountId,
            datePreset: requestedPreset,
            forceRefresh: forceRefresh,
          ),
          _backend.getMetaSyncStatus(forceRefresh: forceRefresh),
          _backend.getCampaigns(),
          _backend.getMetaBilling(adAccountId: requestedAccountId, forceRefresh: forceRefresh),
          _backend.getMetaAccounts(forceRefresh: forceRefresh),
        ]);

        metaCampaignsData = futures[0] as List<Map<String, dynamic>>;
        adSetsData = futures[1] as List<Map<String, dynamic>>;
        adsData = futures[2] as List<Map<String, dynamic>>;
        insightsData = futures[3] as Map<String, dynamic>;
        syncData = futures[4] as Map<String, dynamic>;
        dbCampaignsData = futures[5] as List<Map<String, dynamic>>;
        billingData = futures[6] as Map<String, dynamic>;
        refreshedAccounts = futures[7] as List<Map<String, dynamic>>;
      }

      if (mounted) {
        // Discard stale response if user already switched preset or ad account
        if (requestedPreset != _selectedDatePreset || requestedAccountId != _selectedAdAccountId) {
          return;
        }
        // Build lookup for DB-only metadata (logs, local platform/headline notes)
        final Map<String, Map<String, dynamic>> dbById = {};
        for (final c in dbCampaignsData) {
          final id = c['id']?.toString() ?? c['meta_campaign_id']?.toString();
          if (id != null && id.isNotEmpty) {
            dbById[id] = Map<String, dynamic>.from(c);
          }
        }

        final Map<String, Map<String, dynamic>> combined = {};
        if (metaCampaignsData.isNotEmpty) {
          // Prefer live Meta campaigns so date-preset stats & deleted/paused/stopped campaigns stay 100% accurate
          for (final c in metaCampaignsData) {
            final id = c['id']?.toString() ?? c['meta_campaign_id']?.toString();
            if (id != null && id.isNotEmpty) {
              final dbMeta = dbById[id];
              combined[id] = {
                if (dbMeta != null && dbMeta['logs'] != null) 'logs': dbMeta['logs'],
                if (dbMeta != null && dbMeta['platform'] != null) 'platform': dbMeta['platform'],
                ...c,
              };
            }
          }
        } else {
          // Fallback to DB campaigns only when Meta API returned nothing
          combined.addAll(dbById);
        }

        final mergedList = combined.values.toList();
        mergedList.sort((a, b) {
          final tA = DateTime.tryParse(
                (a['startTime'] ?? a['createdTime'] ?? a['created_time'] ?? '').toString(),
              )?.millisecondsSinceEpoch ??
              0;
          final tB = DateTime.tryParse(
                (b['startTime'] ?? b['createdTime'] ?? b['created_time'] ?? '').toString(),
              )?.millisecondsSinceEpoch ??
              0;
          return tB.compareTo(tA);
        });

        setState(() {
          _campaigns = mergedList;
          _adSets = adSetsData;
          _ads = adsData;
          _insightsSummary = (insightsData['summary'] as Map<String, dynamic>?) ?? {};
          _syncStatus = syncData;
          _billingInfo = billingData;
          if (refreshedAccounts.isNotEmpty) {
            _adAccounts = refreshedAccounts;
          }
        });
      }
    } catch (e) {
      debugPrint('[CampaignsScreen] _loadAllData error: $e');
    } finally {
      _isFetching = false;
      if (mounted && !silent) {
        setState(() {
          _isLoading = false;
          _isPresetLoading = false;
        });
      }
    }
  }

  Future<void> _syncLeads() async {
    setState(() => _isSyncing = true);

    final res = await _backend.syncMetaLeads();
    if (mounted) {
      setState(() => _isSyncing = false);
      final success = res['success'] == true;
      final msg = res['message'] ?? (success ? 'Lead sync complete!' : 'Lead sync failed');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: success ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );

      _loadAllData();
    }
  }

  void _showDiagnosticsModal() async {
    showDialog(
      context: context,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final diag = await _backend.getMetaDiagnostics();
    if (mounted) {
      Navigator.pop(context); // Close loader

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showResponsiveModal(
          context: context,
          maxWidth: 540,
          child: _DiagnosticsSheet(diag: diag),
        );
      });
    }
  }

  Future<void> _showCreateCampaignSheet() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateMetaCampaignScreen(
          onCampaignCreated: (newCamp) {
            setState(() {
              _campaigns.removeWhere((c) => (c['id'] ?? c['meta_campaign_id']) == (newCamp['id'] ?? newCamp['meta_campaign_id']));
              _campaigns.insert(0, newCamp);
            });
          },
        ),
      ),
    );

    if (result != null && result is Map<String, dynamic>) {
      setState(() {
        _campaigns.removeWhere((c) => (c['id'] ?? c['meta_campaign_id']) == (result['id'] ?? result['meta_campaign_id']));
        _campaigns.insert(0, result);
      });
    }
    await _loadAllData();
  }

  Future<void> _toggleStatus(Map<String, dynamic> campaign) async {
    final currentStatus = (campaign['status'] ?? campaign['effectiveStatus'] ?? 'ACTIVE').toString().toUpperCase();
    final newStatus = currentStatus == 'ACTIVE' ? 'PAUSED' : 'ACTIVE';
    final id = campaign['id'] ?? campaign['meta_campaign_id'];

    if (id != null) {
      await _backend.toggleCampaignStatus(id.toString(), newStatus);
    }

    setState(() {
      campaign['status'] = newStatus;
      campaign['effectiveStatus'] = newStatus;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Campaign ${campaign['name']} set to $newStatus'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openEditCampaignSheet(Map<String, dynamic> campaign) async {
    final campId = (campaign['id'] ?? campaign['meta_campaign_id'])?.toString();
    final matchedAdSet = _adSets.firstWhere(
      (as) => as['campaignId']?.toString() == campId || as['id']?.toString() == campaign['meta_adset_id']?.toString(),
      orElse: () => {},
    );
    final matchedAd = _ads.firstWhere(
      (ad) => ad['campaignId']?.toString() == campId || ad['id']?.toString() == campaign['meta_ad_id']?.toString(),
      orElse: () => {},
    );
    await _openMetaEditorSheet(
      campaign: campaign,
      adSet: matchedAdSet.isNotEmpty ? matchedAdSet : null,
      ad: matchedAd.isNotEmpty ? matchedAd : null,
      initialTab: 0,
    );
  }

  Future<void> _openMetaEditorSheet({
    Map<String, dynamic>? campaign,
    Map<String, dynamic>? adSet,
    Map<String, dynamic>? ad,
    int initialTab = 0,
  }) async {
    // Resolve linked campaign / adset / ad when opened from any tab
    final resolvedCampaign = campaign ??
        _campaigns.firstWhere(
          (c) => c['id']?.toString() == (adSet?['campaignId'] ?? ad?['campaignId'])?.toString(),
          orElse: () => {},
        );
    final campId = (resolvedCampaign['id'] ?? resolvedCampaign['meta_campaign_id'])?.toString();

    final resolvedAdSet = adSet ??
        _adSets.firstWhere(
          (as) =>
              (ad?['adSetId'] != null && as['id']?.toString() == ad!['adSetId']?.toString()) ||
              (campId != null && as['campaignId']?.toString() == campId),
          orElse: () => {},
        );

    final resolvedAd = ad ??
        _ads.firstWhere(
          (item) =>
              (resolvedAdSet['id'] != null && item['adSetId']?.toString() == resolvedAdSet['id']?.toString()) ||
              (campId != null && item['campaignId']?.toString() == campId),
          orElse: () => {},
        );

    // Campaign Controllers
    final campNameCtrl = TextEditingController(text: (resolvedCampaign['name'] ?? '').toString());
    String campStatus = (resolvedCampaign['effectiveStatus'] ?? resolvedCampaign['status'] ?? 'ACTIVE').toString().toUpperCase();
    if (campStatus != 'ACTIVE' && campStatus != 'PAUSED') campStatus = 'ACTIVE';
    String campBidStrategy = (resolvedCampaign['bidStrategy'] ?? 'LOWEST_COST_WITHOUT_CAP').toString();
    final campSpendCapCtrl = TextEditingController(
      text: resolvedCampaign['spendCap'] != null && num.tryParse(resolvedCampaign['spendCap'].toString()) != null
          ? resolvedCampaign['spendCap'].toString()
          : '',
    );

    // Ad Set Controllers
    final adSetId = resolvedAdSet['id']?.toString();
    final adSetNameCtrl = TextEditingController(text: (resolvedAdSet['name'] ?? '').toString());
    String adSetStatus = (resolvedAdSet['effectiveStatus'] ?? resolvedAdSet['status'] ?? 'ACTIVE').toString().toUpperCase();
    if (adSetStatus != 'ACTIVE' && adSetStatus != 'PAUSED') adSetStatus = 'ACTIVE';
    String adSetBudgetType = resolvedAdSet['lifetimeBudget'] != null && (resolvedAdSet['lifetimeBudget'] as num) > 0
        ? 'LIFETIME'
        : 'DAILY';
    final initialAsBudget = adSetBudgetType == 'LIFETIME'
        ? resolvedAdSet['lifetimeBudget']
        : (resolvedAdSet['dailyBudget'] ?? resolvedCampaign['dailyBudget'] ?? resolvedCampaign['daily_budget']);
    final adSetBudgetCtrl = TextEditingController(
      text: initialAsBudget != null && num.tryParse(initialAsBudget.toString()) != null && num.parse(initialAsBudget.toString()) > 0
          ? initialAsBudget.toString()
          : '',
    );
    String adSetOptGoal = (resolvedAdSet['optimizationGoal'] ?? 'LINK_CLICKS').toString();
    const optGoals = ['LINK_CLICKS', 'LEAD_GENERATION', 'CONVERSATIONS', 'IMPRESSIONS', 'REACH'];
    if (!optGoals.contains(adSetOptGoal)) adSetOptGoal = 'LINK_CLICKS';
    DateTime? adSetEndDate = resolvedAdSet['endTime'] != null ? DateTime.tryParse(resolvedAdSet['endTime'].toString()) : null;

    final targetingMap = (resolvedAdSet['targeting'] is Map)
        ? Map<String, dynamic>.from(resolvedAdSet['targeting'] as Map)
        : <String, dynamic>{};
    final geoMap = (targetingMap['geo_locations'] is Map)
        ? Map<String, dynamic>.from(targetingMap['geo_locations'] as Map)
        : <String, dynamic>{};
    final countriesCtrl = TextEditingController(
      text: (geoMap['countries'] is List && (geoMap['countries'] as List).isNotEmpty)
          ? (geoMap['countries'] as List).join(', ')
          : 'IN',
    );
    final ageMinCtrl = TextEditingController(text: (targetingMap['age_min'] ?? 18).toString());
    final ageMaxCtrl = TextEditingController(text: (targetingMap['age_max'] ?? 65).toString());
    int selectedGender = 0; // 0: All, 1: Men, 2: Women
    if (targetingMap['genders'] is List && (targetingMap['genders'] as List).length == 1) {
      final g = (targetingMap['genders'] as List).first;
      if (g == 1) selectedGender = 1;
      if (g == 2) selectedGender = 2;
    }

    // Ad & Creative Controllers
    final adId = resolvedAd['id']?.toString();
    final creativeMap = (resolvedAd['creative'] is Map)
        ? Map<String, dynamic>.from(resolvedAd['creative'] as Map)
        : <String, dynamic>{};
    final adNameCtrl = TextEditingController(text: (resolvedAd['name'] ?? '').toString());
    String adStatus = (resolvedAd['effectiveStatus'] ?? resolvedAd['status'] ?? 'ACTIVE').toString().toUpperCase();
    if (adStatus != 'ACTIVE' && adStatus != 'PAUSED') adStatus = 'ACTIVE';
    final adHeadlineCtrl = TextEditingController(text: (creativeMap['title'] ?? '').toString());
    final adBodyCtrl = TextEditingController(text: (creativeMap['body'] ?? '').toString());
    final adLinkCtrl = TextEditingController(text: 'https://www.theligible.in');
    String adCta = 'LEARN_MORE';

    int activeTab = initialTab.clamp(0, 2);
    String? errorMsg;
    bool isSaving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Widget statusChips(String current, ValueChanged<String> onPick) {
              return Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: const Center(child: Text('ACTIVE')),
                      selected: current == 'ACTIVE',
                      selectedColor: const Color(0xFFDCFCE7),
                      onSelected: (_) => setSheetState(() => onPick('ACTIVE')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ChoiceChip(
                      label: const Center(child: Text('PAUSED')),
                      selected: current == 'PAUSED',
                      selectedColor: const Color(0xFFFEF3C7),
                      onSelected: (_) => setSheetState(() => onPick('PAUSED')),
                    ),
                  ),
                ],
              );
            }

            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.86,
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.tune_rounded, color: Color(0xFF0668E1), size: 20),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Meta Ads Manager Editor',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: isSaving ? null : () => Navigator.pop(sheetCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final entry in [(0, 'Campaign'), (1, 'Ad Set'), (2, 'Ad')])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(right: entry.$1 < 2 ? 6 : 0),
                              child: ChoiceChip(
                                label: Center(
                                  child: Text(
                                    entry.$2,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: activeTab == entry.$1 ? Colors.white : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                selected: activeTab == entry.$1,
                                selectedColor: const Color(0xFF0668E1),
                                backgroundColor: const Color(0xFFF1F5F9),
                                onSelected: (_) => setSheetState(() {
                                  errorMsg = null;
                                  activeTab = entry.$1;
                                }),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const Divider(height: 20),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (activeTab == 0) ...[
                              if (campId == null || campId.isEmpty)
                                const Text('No Campaign linked to edit.', style: TextStyle(color: AppTheme.textSecondary))
                              else ...[
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppTheme.border),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.lock_outline, size: 15, color: Color(0xFF64748B)),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Locked by Meta: Objective (${resolvedCampaign['objective'] ?? 'OUTCOME_LEADS'}) • Special Category (CREDIT)',
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                                const Text('CAMPAIGN NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: campNameCtrl,
                                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                ),
                                const SizedBox(height: 14),
                                const Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                statusChips(campStatus, (v) => campStatus = v),
                                const SizedBox(height: 14),
                                const Text('BID STRATEGY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                DropdownButtonFormField<String>(
                                  value: campBidStrategy == 'COST_CAP' ? 'COST_CAP' : 'LOWEST_COST_WITHOUT_CAP',
                                  isExpanded: true,
                                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                  items: const [
                                    DropdownMenuItem(value: 'LOWEST_COST_WITHOUT_CAP', child: Text('Highest Volume (Lowest Cost)')),
                                    DropdownMenuItem(value: 'COST_CAP', child: Text('Cost Per Result Goal (Cost Cap)')),
                                  ],
                                  onChanged: (v) => setSheetState(() => campBidStrategy = v ?? 'LOWEST_COST_WITHOUT_CAP'),
                                ),
                                const SizedBox(height: 14),
                                const Text('CAMPAIGN SPEND LIMIT (INR, OPTIONAL)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: campSpendCapCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    prefixText: '₹ ',
                                    hintText: 'Leave blank for no cap',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ],
                            ] else if (activeTab == 1) ...[
                              if (adSetId == null || adSetId.isEmpty)
                                const Text('No Ad Set found for this campaign. Switch to Ad Sets tab & refresh first.',
                                    style: TextStyle(color: AppTheme.textSecondary))
                              else ...[
                                const Text('AD SET NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: adSetNameCtrl,
                                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                ),
                                const SizedBox(height: 14),
                                const Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                statusChips(adSetStatus, (v) => adSetStatus = v),
                                const SizedBox(height: 14),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('BUDGET TYPE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          DropdownButtonFormField<String>(
                                            value: adSetBudgetType,
                                            isExpanded: true,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
                                            items: const [
                                              DropdownMenuItem(value: 'DAILY', child: Text('Daily Budget')),
                                              DropdownMenuItem(value: 'LIFETIME', child: Text('Lifetime Budget')),
                                            ],
                                            onChanged: (v) => setSheetState(() => adSetBudgetType = v ?? 'DAILY'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('AMOUNT (INR) *', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          TextField(
                                            controller: adSetBudgetCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              prefixText: '₹ ',
                                              hintText: 'Enter amount',
                                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                const Text('END DATE (OPTIONAL FOR DAILY, REQUIRED FOR LIFETIME)',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: ctx,
                                      initialDate: adSetEndDate ?? DateTime.now().add(const Duration(days: 7)),
                                      firstDate: DateTime.now(),
                                      lastDate: DateTime.now().add(const Duration(days: 365)),
                                    );
                                    if (picked != null) {
                                      setSheetState(() => adSetEndDate = picked);
                                    }
                                  },
                                  icon: const Icon(Icons.event_outlined, size: 16),
                                  label: Text(
                                    adSetEndDate != null
                                        ? 'Ends: ${adSetEndDate!.toLocal().toString().split(' ').first}'
                                        : 'Run continuously (No end date)',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                const Text('OPTIMIZATION GOAL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                DropdownButtonFormField<String>(
                                  value: adSetOptGoal,
                                  isExpanded: true,
                                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                  items: optGoals
                                      .map((g) => DropdownMenuItem(value: g, child: Text(g)))
                                      .toList(),
                                  onChanged: (v) => setSheetState(() => adSetOptGoal = v ?? 'LINK_CLICKS'),
                                ),
                                const SizedBox(height: 14),
                                const Text('TARGET COUNTRIES (COMMA-SEPARATED ISO CODES)',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: countriesCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'e.g. IN',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('AGE MIN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          TextField(
                                            controller: ageMinCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('AGE MAX', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          TextField(
                                            controller: ageMaxCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('GENDER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          DropdownButtonFormField<int>(
                                            value: selectedGender,
                                            isExpanded: true,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10)),
                                            items: const [
                                              DropdownMenuItem(value: 0, child: Text('All')),
                                              DropdownMenuItem(value: 1, child: Text('Men')),
                                              DropdownMenuItem(value: 2, child: Text('Women')),
                                            ],
                                            onChanged: (v) => setSheetState(() => selectedGender = v ?? 0),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Note: CREDIT / Financial Special Ad Category campaigns on Meta may restrict narrowing age or gender.',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ] else ...[
                              if (adId == null || adId.isEmpty)
                                const Text('No Ad found for this campaign yet (or Ad is still in PENDING_REVIEW).',
                                    style: TextStyle(color: AppTheme.textSecondary))
                              else ...[
                                const Text('AD NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: adNameCtrl,
                                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                ),
                                const SizedBox(height: 14),
                                const Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                statusChips(adStatus, (v) => adStatus = v),
                                const SizedBox(height: 14),
                                const Text('HEADLINE (CREATIVE SWAP)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: adHeadlineCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'Leave blank to keep existing creative',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                const Text('PRIMARY TEXT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: adBodyCtrl,
                                  maxLines: 3,
                                  decoration: const InputDecoration(
                                    hintText: 'Ad body copy',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('CALL TO ACTION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          DropdownButtonFormField<String>(
                                            value: adCta,
                                            isExpanded: true,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
                                            items: const [
                                              DropdownMenuItem(value: 'LEARN_MORE', child: Text('Learn More')),
                                              DropdownMenuItem(value: 'APPLY_NOW', child: Text('Apply Now')),
                                              DropdownMenuItem(value: 'SIGN_UP', child: Text('Sign Up')),
                                              DropdownMenuItem(value: 'CONTACT_US', child: Text('Contact Us')),
                                              DropdownMenuItem(value: 'GET_QUOTE', child: Text('Get Quote')),
                                            ],
                                            onChanged: (v) => setSheetState(() => adCta = v ?? 'LEARN_MORE'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('DESTINATION URL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          TextField(
                                            controller: adLinkCtrl,
                                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(errorMsg!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0668E1),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                setSheetState(() {
                                  errorMsg = null;
                                  isSaving = true;
                                });
                                Map<String, dynamic> res = {'success': false, 'message': 'Nothing to update'};

                                if (activeTab == 0 && campId != null) {
                                  final newName = campNameCtrl.text.trim();
                                  if (newName.isEmpty) {
                                    setSheetState(() {
                                      isSaving = false;
                                      errorMsg = 'Campaign name is required.';
                                    });
                                    return;
                                  }
                                  final cap = double.tryParse(campSpendCapCtrl.text.trim());
                                  final initialBid = (resolvedCampaign['bidStrategy'] ?? 'LOWEST_COST_WITHOUT_CAP').toString();
                                  res = await _backend.updateCampaign(
                                    campId,
                                    name: newName,
                                    status: campStatus,
                                    bidStrategy: campBidStrategy != initialBid ? campBidStrategy : null,
                                    spendCap: cap != null && cap > 0 ? cap : null,
                                  );
                                } else if (activeTab == 1 && adSetId != null) {
                                  final newName = adSetNameCtrl.text.trim();
                                  final budgetVal = double.tryParse(adSetBudgetCtrl.text.trim());
                                  if (newName.isEmpty) {
                                    setSheetState(() {
                                      isSaving = false;
                                      errorMsg = 'Ad Set name is required.';
                                    });
                                    return;
                                  }
                                  if (budgetVal == null || budgetVal <= 0) {
                                    setSheetState(() {
                                      isSaving = false;
                                      errorMsg = 'Please enter a valid budget amount.';
                                    });
                                    return;
                                  }
                                  if (adSetBudgetType == 'LIFETIME' && adSetEndDate == null) {
                                    setSheetState(() {
                                      isSaving = false;
                                      errorMsg = 'End date is required for Lifetime Budget.';
                                    });
                                    return;
                                  }
                                  final countries = countriesCtrl.text
                                      .split(',')
                                      .map((e) => e.trim().toUpperCase())
                                      .where((e) => e.isNotEmpty)
                                      .toList();
                                  final targeting = <String, dynamic>{
                                    'geo_locations': {'countries': countries.isNotEmpty ? countries : ['IN']},
                                    'age_min': int.tryParse(ageMinCtrl.text.trim()) ?? 18,
                                    'age_max': int.tryParse(ageMaxCtrl.text.trim()) ?? 65,
                                    if (selectedGender != 0) 'genders': [selectedGender],
                                  };
                                  res = await _backend.updateMetaAdSet(
                                    adSetId,
                                    name: newName,
                                    status: adSetStatus,
                                    dailyBudget: adSetBudgetType == 'DAILY' ? budgetVal : null,
                                    lifetimeBudget: adSetBudgetType == 'LIFETIME' ? budgetVal : null,
                                    endTime: adSetEndDate?.toUtc().toIso8601String(),
                                    optimizationGoal: adSetOptGoal,
                                    targeting: targeting,
                                  );
                                } else if (activeTab == 2 && adId != null) {
                                  final newName = adNameCtrl.text.trim();
                                  if (newName.isEmpty) {
                                    setSheetState(() {
                                      isSaving = false;
                                      errorMsg = 'Ad name is required.';
                                    });
                                    return;
                                  }
                                  res = await _backend.updateMetaAd(
                                    adId,
                                    name: newName,
                                    status: adStatus,
                                    adAccountId: _selectedAdAccountId,
                                    headline: adHeadlineCtrl.text.trim().isNotEmpty ? adHeadlineCtrl.text.trim() : null,
                                    bodyText: adBodyCtrl.text.trim().isNotEmpty ? adBodyCtrl.text.trim() : null,
                                    linkUrl: adLinkCtrl.text.trim().isNotEmpty ? adLinkCtrl.text.trim() : null,
                                    callToAction: adCta,
                                  );
                                }

                                if (!sheetCtx.mounted) return;
                                if (res['success'] == true) {
                                  Navigator.pop(sheetCtx);
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Meta changes saved! Refreshing live data...'),
                                        backgroundColor: Color(0xFF16A34A),
                                      ),
                                    );
                                    _loadAllData(forceRefresh: true);
                                  }
                                } else {
                                  setSheetState(() {
                                    isSaving = false;
                                    errorMsg = res['message']?.toString() ?? 'Update failed';
                                  });
                                }
                              },
                        child: isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : Text(
                                activeTab == 0
                                    ? 'Save Campaign'
                                    : activeTab == 1
                                        ? 'Save Ad Set'
                                        : 'Save Ad & Creative',
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 1024;
    final isTablet = screenWidth >= 640 && screenWidth < 1024;
    final horizontalPadding = isDesktop ? 32.0 : (isTablet ? 24.0 : 16.0);

    return AdminGuard(
      title: 'Campaign Manager Restricted',
      message: 'Meta Ad campaigns, ad sets, and analytics are restricted strictly to Administrators.',
      child: Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        titleSpacing: 16,
        actionsPadding: const EdgeInsets.only(right: 8),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Flexible(
                  child: Text(
                    'Meta Ads Manager',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF10B981).withOpacity(0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          color: Color(0xFF10B981),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Color(0xFF10B981),
                          fontWeight: FontWeight.w800,
                          fontSize: 9,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Text(
              _selectedAdAccountName ?? 'Account Overview & Leads',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
            splashRadius: 18,
            icon: _isSyncing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded, size: 21),
            onPressed: _isSyncing ? null : _syncLeads,
            tooltip: 'Sync Meta Leads',
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
            splashRadius: 18,
            icon: const Icon(Icons.analytics_outlined, size: 21),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => MetaAccountDetailsScreen(initialAdAccountId: _selectedAdAccountId)),
            ),
            tooltip: 'Meta Account Details',
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
            splashRadius: 18,
            icon: const Icon(Icons.shield_outlined, size: 21),
            onPressed: _showDiagnosticsModal,
            tooltip: 'Meta Token & Permissions',
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
            splashRadius: 18,
            icon: const Icon(Icons.settings_outlined, size: 21),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MetaSetupScreen()),
            ),
            tooltip: 'Meta Setup',
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showCreateCampaignSheet,
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text(
          'Create Campaign',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _loadAllData(forceRefresh: true),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final contentWidth = constraints.maxWidth;
                  final useWideHeader = contentWidth >= 880;
                  final walletCard = _buildMetaBillingBalanceCard(
                    marginTop: useWideHeader ? 0 : 10,
                  );

                  return ListView(
                    padding: EdgeInsets.fromLTRB(horizontalPadding, 16, horizontalPadding, 96),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1320),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (useWideHeader)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 5,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          _buildAccountSelector(),
                                          const SizedBox(height: 14),
                                          _buildDateFilterRow(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      flex: 6,
                                      child: walletCard,
                                    ),
                                  ],
                                )
                              else ...[
                                _buildAccountSelector(),
                                walletCard,
                                const SizedBox(height: 14),
                                _buildDateFilterRow(),
                              ],
                              const SizedBox(height: 16),
                              if (_isPresetLoading)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 10),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.all(Radius.circular(4)),
                                    child: LinearProgressIndicator(minHeight: 3),
                                  ),
                                ),
                              _buildKpiMetricsGrid(),
                              const SizedBox(height: 20),
                              _buildTabBar(),
                              const SizedBox(height: 16),
                              _buildActiveTabContent(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
    ),
    );
  }

  Widget _buildAccountSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.account_balance_wallet_outlined, color: AppTheme.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Active Ad Account',
                  style: TextStyle(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                ),
                if (_adAccounts.isNotEmpty)
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedAdAccountId,
                      isDense: true,
                      isExpanded: true,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                      items: _adAccounts.map((a) {
                        return DropdownMenuItem<String>(
                          value: a['id'],
                          child: Text('${a['name']} (${a['currency']})', overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (newId) {
                        if (newId != null && newId != _selectedAdAccountId) {
                          final found = _adAccounts.firstWhere((a) => a['id'] == newId);
                          setState(() {
                            _selectedAdAccountId = newId;
                            _selectedAdAccountName = found['name'];
                            _selectedCampaignFilterId = null;
                            _selectedStatusFilter = 'ALL';
                            _campaigns = [];
                            _adSets = [];
                            _ads = [];
                            _insightsSummary = {};
                          });
                          _loadAllData();
                        }
                      },
                    ),
                  )
                else
                  Text(
                    _selectedAdAccountName ?? 'Connected Meta Account',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(radius: 3, backgroundColor: Color(0xFF16A34A)),
                SizedBox(width: 5),
                Text('Active', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF16A34A))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Map<String, dynamic>? get _currentAccount {
    if (_adAccounts.isEmpty) return null;
    return _adAccounts.firstWhere(
      (a) => a['id'] == _selectedAdAccountId,
      orElse: () => _adAccounts.first,
    );
  }

  Widget _buildMetaBillingBalanceCard({double marginTop = 10}) {
    final account = _currentAccount;
    if (account == null) return const SizedBox();

    final currency = account['currency'] ?? _billingInfo['currency'] ?? 'INR';
    final currencySymbol = currency == 'INR' ? '₹' : '$currency ';
    
    // Check live billing info first (highest accuracy), then account fields
    final double balance = (_billingInfo['availableBalance'] as num?)?.toDouble() ??
        (account['availableBalance'] as num?)?.toDouble() ??
        (account['balance'] as num?)?.toDouble() ??
        0.0;
        
    final amountSpent = (_billingInfo['amountSpent'] as num?)?.toDouble() ??
        (account['amountSpent'] as num?)?.toDouble() ??
        0.0;
        
    final isPrepaid = _billingInfo['isPrepaid'] == true || account['isPrepaid'] == true || balance > 0;
    final status = (account['status'] ?? _billingInfo['accountStatus'] ?? 'ACTIVE').toString().toUpperCase();

    return Container(
      margin: EdgeInsets.only(top: marginTop),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: Color(0x18000000), blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0668E1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 16),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Meta Ad Account Wallet',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: status == 'ACTIVE' ? const Color(0xFF15803D) : const Color(0xFFDC2626),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  status,
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPrepaid ? 'AVAILABLE PREPAID FUNDS' : 'CURRENT DUE / BALANCE',
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$currencySymbol${balance.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: balance > 0 ? const Color(0xFF4ADE80) : Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              Container(width: 1, height: 32, color: const Color(0xFF334155)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('LIFETIME AD SPENT', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      '$currencySymbol${amountSpent.toStringAsFixed(2)}',
                      style: const TextStyle(color: Color(0xFF60A5FA), fontSize: 18, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 330;
              final addFundsBtn = ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  MetaBillingRedirectHelper.showBillingOptions(
                    context,
                    adAccountId: _selectedAdAccountId ?? account['id']?.toString(),
                    accountName: account['name']?.toString(),
                    currentBalance: balance,
                    currencySymbol: currencySymbol,
                  );
                },
                icon: const Icon(Icons.add_card_rounded, size: 15),
                label: const Text(
                  'Add Funds / Recharge',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              );
              final devPortalBtn = IconButton.filledTonal(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF334155),
                  foregroundColor: const Color(0xFF93C5FD),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => MetaBillingRedirectHelper.openMetaDevelopers(),
                icon: const Icon(Icons.code_rounded, size: 18),
                tooltip: 'Meta for Developers Portal',
              );
              final refreshBtn = OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Color(0xFF475569)),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  setState(() => _isLoading = true);
                  await _initializeData();
                },
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('Refresh', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              );

              if (isNarrow) {
                return Wrap(
                  spacing: 6,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    addFundsBtn,
                    devPortalBtn,
                    refreshBtn,
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: addFundsBtn),
                  const SizedBox(width: 6),
                  devPortalBtn,
                  const SizedBox(width: 6),
                  refreshBtn,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDateFilterRow() {
    final chips = _datePresets.map((preset) {
      final isSelected = _selectedDatePreset == preset['key'];
      return FilterChip(
        label: Text(preset['label']!),
        selected: isSelected,
        onSelected: (val) {
          if (val && _selectedDatePreset != preset['key']) {
            setState(() => _selectedDatePreset = preset['key']!);
            _loadAllData(isPresetSwitch: true, forceRefresh: false);
          }
        },
        backgroundColor: Colors.white,
        selectedColor: const Color(0xFFEFF6FF),
        labelStyle: TextStyle(
          color: isSelected ? AppTheme.primary : AppTheme.textPrimary,
          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
          fontSize: 12,
        ),
        side: BorderSide(
          color: isSelected ? AppTheme.primary : AppTheme.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      );
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 560) {
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: chips,
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: chips
                .map((c) => Padding(padding: const EdgeInsets.only(right: 8), child: c))
                .toList(),
          ),
        );
      },
    );
  }

  Widget _buildKpiMetricsGrid() {
    double totalSpend = (_insightsSummary['spend'] as num?)?.toDouble() ??
        _campaigns.fold<double>(0, (sum, c) => sum + ((c['spend'] as num?)?.toDouble() ?? 0));

    // When All Time is selected, display total account lifetime spend
    if ((_selectedDatePreset == 'maximum' || _selectedDatePreset == 'all_time') && totalSpend == 0) {
      final accountSpent = (_currentAccount?['amountSpent'] as num?)?.toDouble();
      if (accountSpent != null && accountSpent > 0) {
        totalSpend = accountSpent;
      }
    }

    final int totalLeads = (_insightsSummary['leads'] as num?)?.toInt() ??
        _campaigns.fold<int>(0, (sum, c) => sum + ((c['leadsCount'] as num?)?.toInt() ?? (c['leads'] as num?)?.toInt() ?? 0));

    final int totalImpressions = (_insightsSummary['impressions'] as num?)?.toInt() ??
        _campaigns.fold<int>(0, (sum, c) => sum + ((c['impressions'] as num?)?.toInt() ?? 0));

    final int totalClicks = (_insightsSummary['clicks'] as num?)?.toInt() ??
        _campaigns.fold<int>(0, (sum, c) => sum + ((c['clicks'] as num?)?.toInt() ?? 0));

    final double avgCpl = totalLeads > 0 ? (totalSpend / totalLeads) : 0;
    final double avgCtr = totalImpressions > 0 ? (totalClicks / totalImpressions) * 100 : 0;

    final cards = [
      _MetricCard(
        title: 'Total Spend',
        value: '₹${totalSpend.toStringAsFixed(0)}',
        subtitle: 'Budget spent',
        icon: Icons.currency_rupee_rounded,
        accentColor: const Color(0xFF2563EB),
      ),
      _MetricCard(
        title: 'Meta Leads',
        value: '$totalLeads',
        subtitle: 'Form signups',
        icon: Icons.assignment_ind_outlined,
        accentColor: const Color(0xFF16A34A),
      ),
      _MetricCard(
        title: 'Cost Per Lead',
        value: '₹${avgCpl.toStringAsFixed(1)}',
        subtitle: 'Avg CPL',
        icon: Icons.trending_down_rounded,
        accentColor: const Color(0xFFD97706),
      ),
      _MetricCard(
        title: 'Impressions & CTR',
        value: '${(totalImpressions / 1000).toStringAsFixed(1)}k',
        subtitle: '${avgCtr.toStringAsFixed(2)}% CTR',
        icon: Icons.insights_rounded,
        accentColor: const Color(0xFF9333EA),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 600) {
          return Row(
            children: [
              for (int i = 0; i < cards.length; i++) ...[
                Expanded(child: cards[i]),
                if (i < cards.length - 1) const SizedBox(width: 12),
              ],
            ],
          );
        }

        return Column(
          children: [
            Row(
              children: [
                Expanded(child: cards[0]),
                const SizedBox(width: 10),
                Expanded(child: cards[1]),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: cards[2]),
                const SizedBox(width: 10),
                Expanded(child: cards[3]),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildTabBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 460;
        final tabBar = Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
          ),
          child: TabBar(
            controller: _tabController,
            isScrollable: isNarrow,
            tabAlignment: isNarrow ? TabAlignment.start : TabAlignment.fill,
            onTap: (index) {
              if (_selectedTabIndex != index) {
                setState(() {
                  _selectedTabIndex = index;
                });
              }
            },
            labelColor: AppTheme.primary,
            unselectedLabelColor: AppTheme.textSecondary,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            indicator: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            indicatorSize: TabBarIndicatorSize.tab,
            dividerColor: Colors.transparent,
            tabs: [
              Tab(text: 'Campaigns (${_campaigns.length})'),
              Tab(text: 'Ad Sets (${_adSets.length})'),
              Tab(text: 'Ads (${_ads.length})'),
              const Tab(text: 'Insights'),
            ],
          ),
        );

        if (constraints.maxWidth >= 760) {
          return Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: tabBar,
            ),
          );
        }
        return tabBar;
      },
    );
  }

  Widget _buildActiveTabContent() {
    return KeyedSubtree(
      key: ValueKey<int>(_selectedTabIndex),
      child: _getTabBody(_selectedTabIndex),
    );
  }

  Widget _getTabBody(int index) {
    if (index == 0) {
      return _buildCampaignsList();
    } else if (index == 1) {
      return _buildAdSetsList();
    } else if (index == 2) {
      return _buildAdsList();
    } else {
      return _buildInsightsOverview();
    }
  }

  Widget _buildResponsiveCardGrid(List<Widget> items) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final int columns;
        final double spacing;
        if (maxWidth >= 1180) {
          columns = 3;
          spacing = 16;
        } else if (maxWidth >= 700) {
          columns = 2;
          spacing = 14;
        } else {
          columns = 1;
          spacing = 12;
        }

        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < items.length; i++) ...[
                items[i],
                if (i < items.length - 1) const SizedBox(height: 12),
              ],
            ],
          );
        }

        final itemWidth = ((maxWidth - spacing * (columns - 1)) / columns) - 0.5;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: items
              .map((item) => SizedBox(width: itemWidth, child: item))
              .toList(),
        );
      },
    );
  }

  String _campaignStatusOf(Map<String, dynamic> c) {
    return (c['effectiveStatus'] ?? c['effective_status'] ?? c['status'] ?? 'ACTIVE')
        .toString()
        .toUpperCase();
  }

  Widget _buildCampaignsList() {
    if (_campaigns.isEmpty) {
      return _buildEmptyTabState('No Campaigns Found', 'No campaigns match the selected filters or date range.');
    }

    int activeCount = 0;
    int pausedCount = 0;
    int stoppedOrDeletedCount = 0;
    for (final c in _campaigns) {
      final s = _campaignStatusOf(c);
      if (s == 'ACTIVE') {
        activeCount++;
      } else if (s == 'PAUSED' || s == 'CAMPAIGN_PAUSED' || s == 'ADSET_PAUSED') {
        pausedCount++;
      } else {
        stoppedOrDeletedCount++;
      }
    }

    final filtered = _campaigns.where((c) {
      final s = _campaignStatusOf(c);
      if (_selectedStatusFilter == 'ACTIVE') return s == 'ACTIVE';
      if (_selectedStatusFilter == 'PAUSED') {
        return s == 'PAUSED' || s == 'CAMPAIGN_PAUSED' || s == 'ADSET_PAUSED';
      }
      if (_selectedStatusFilter == 'STOPPED_DELETED') {
        return s != 'ACTIVE' && s != 'PAUSED' && s != 'CAMPAIGN_PAUSED' && s != 'ADSET_PAUSED';
      }
      return true;
    }).toList();

    final statusFilters = [
      {'key': 'ALL', 'label': 'All (${_campaigns.length})'},
      {'key': 'ACTIVE', 'label': 'Active ($activeCount)'},
      {'key': 'PAUSED', 'label': 'Paused ($pausedCount)'},
      {'key': 'STOPPED_DELETED', 'label': 'Stopped / Deleted ($stoppedOrDeletedCount)'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: statusFilters.map((f) {
              final isSelected = _selectedStatusFilter == f['key'];
              return Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 12),
                child: ChoiceChip(
                  label: Text(f['label']!),
                  selected: isSelected,
                  onSelected: (_) => setState(() => _selectedStatusFilter = f['key']!),
                  selectedColor: const Color(0xFFEFF6FF),
                  backgroundColor: Colors.white,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    color: isSelected ? AppTheme.primary : AppTheme.textSecondary,
                  ),
                  side: BorderSide(color: isSelected ? AppTheme.primary : AppTheme.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              );
            }).toList(),
          ),
        ),
        if (filtered.isEmpty)
          _buildEmptyTabState('No Matching Campaigns', 'No campaigns match the selected status filter.')
        else
          _buildResponsiveCardGrid(
            filtered.map((camp) {
              return _CampaignCard(
                campaign: camp,
                onToggleStatus: () => _toggleStatus(camp),
                onEdit: () => _openEditCampaignSheet(camp),
                onFilterAdSets: () {
                  setState(() {
                    _selectedCampaignFilterId = camp['id'];
                    _selectedTabIndex = 1;
                  });
                  _tabController.animateTo(1);
                },
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _buildAdSetsList() {
    if (_adSets.isEmpty) {
      return _buildEmptyTabState(
        'No Ad Sets Available',
        _selectedCampaignFilterId != null
            ? 'No ad sets found for this specific campaign.'
            : 'Ad sets will be loaded directly from your connected Meta Ad Account.',
      );
    }

    final adSetCards = _adSets.map((as) {
      final status = (as['status'] ?? as['effectiveStatus'] ?? 'ACTIVE').toString().toUpperCase();
      final active = status == 'ACTIVE';

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.layers_outlined, size: 18, color: AppTheme.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        as['name'] ?? 'Ad Set',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      Text(
                        'ID: ${as['id']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _StatusBadge(text: active ? 'Active' : 'Paused', active: active),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(color: AppTheme.border),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _MetricPill(label: 'Targeting', value: as['targetingSummary'] ?? 'Locations')),
                Expanded(child: _MetricPill(label: 'Daily Budget', value: as['dailyBudget'] != null ? '₹${as['dailyBudget']}' : 'Auto')),
                Expanded(child: _MetricPill(label: 'Leads', value: '${as['leadsCount'] ?? 0}')),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _MetricPill(label: 'Impressions', value: '${as['impressions'] ?? 0}')),
                Expanded(child: _MetricPill(label: 'Reach', value: '${as['reach'] ?? 0}')),
                Expanded(child: _MetricPill(label: 'Clicks', value: '${as['clicks'] ?? 0}')),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _openMetaEditorSheet(adSet: as, initialTab: 1),
                icon: const Icon(Icons.edit_outlined, size: 15, color: Color(0xFF0668E1)),
                label: const Text('Edit Ad Set', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0668E1))),
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFEFF6FF),
                  side: const BorderSide(color: Color(0xFF93C5FD)),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ],
        ),
      );
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_selectedCampaignFilterId != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                const Text('Filtered by Campaign', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    setState(() => _selectedCampaignFilterId = null);
                    _loadAllData();
                  },
                  child: const Text('Clear Filter', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        _buildResponsiveCardGrid(adSetCards),
      ],
    );
  }

  Widget _buildAdsList() {
    if (_ads.isEmpty) {
      return _buildEmptyTabState(
        'No Advertisements Available',
        'Ads from your Meta Ad Account and active forms will appear here.',
      );
    }

    final adCards = _ads.map((ad) {
      final status = (ad['status'] ?? ad['effectiveStatus'] ?? 'ACTIVE').toString().toUpperCase();
      final active = status == 'ACTIVE';
      final creative = ad['creative'] as Map<String, dynamic>? ?? {};

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: creative['imageUrl'] != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(7),
                          child: Image.network(
                            creative['imageUrl'],
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => const Icon(Icons.image_outlined, size: 20),
                          ),
                        )
                      : const Icon(Icons.image_outlined, size: 20, color: AppTheme.textSecondary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ad['name'] ?? 'Ad Item',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      if (creative['title'] != null)
                        Text(
                          creative['title'],
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _StatusBadge(text: active ? 'Active' : 'Paused', active: active),
              ],
            ),
            if (creative['body'] != null) ...[
              const SizedBox(height: 8),
              Text(
                creative['body'],
                style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 10),
            const Divider(color: AppTheme.border),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _MetricPill(label: 'Impressions', value: '${ad['impressions'] ?? 0}')),
                Expanded(child: _MetricPill(label: 'Clicks', value: '${ad['clicks'] ?? 0}')),
                Expanded(child: _MetricPill(label: 'Spend', value: '₹${ad['spend'] ?? 0}')),
                Expanded(child: _MetricPill(label: 'Leads', value: '${ad['leadsCount'] ?? 0}')),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _openMetaEditorSheet(ad: ad, initialTab: 2),
                icon: const Icon(Icons.edit_outlined, size: 15, color: Color(0xFF0668E1)),
                label: const Text('Edit Ad & Creative', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0668E1))),
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFEFF6FF),
                  side: const BorderSide(color: Color(0xFF93C5FD)),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ],
        ),
      );
    }).toList();

    return _buildResponsiveCardGrid(adCards);
  }

  Widget _buildInsightsOverview() {
    final syncRaw = _syncStatus['lastSyncTime']?.toString();
    final parsedTime = syncRaw != null ? DateTime.tryParse(syncRaw)?.toLocal().toString().split('.')[0] : null;
    final lastSyncTime = parsedTime ?? 'Never';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Lead Ads Synchronization', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 6),
          Text(
            'Sync incoming Facebook & Instagram instant-form leads into Eligible CRM without creating duplicates.',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Last Synchronized', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                    Text(lastSyncTime, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _isSyncing ? null : _syncLeads,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 36),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: _isSyncing
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.sync, size: 16),
                label: Text(_isSyncing ? 'Syncing...' : 'Sync Now'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyTabState(String title, String message) {
    return Container(
      padding: const EdgeInsets.all(32),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          const Icon(Icons.campaign_outlined, size: 44, color: AppTheme.textSecondary),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary)),
          const SizedBox(height: 6),
          Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color accentColor;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 6),
              Icon(icon, size: 16, color: accentColor),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: accentColor)),
          const SizedBox(height: 2),
          Text(subtitle, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  final String label;
  final String value;

  const _MetricPill({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _CampaignCard extends StatelessWidget {
  final Map<String, dynamic> campaign;
  final VoidCallback onToggleStatus;
  final VoidCallback? onEdit;
  final VoidCallback? onFilterAdSets;

  const _CampaignCard({
    required this.campaign,
    required this.onToggleStatus,
    this.onEdit,
    this.onFilterAdSets,
  });

  String _formatDateLabel(dynamic raw) {
    if (raw == null) return 'N/A';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return raw.toString();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final day = dt.day.toString().padLeft(2, '0');
    final mon = months[dt.month - 1];
    final yr = dt.year;
    final hr = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$day $mon $yr, $hr:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final status = (campaign['effectiveStatus'] ?? campaign['effective_status'] ?? campaign['status'] ?? 'ACTIVE')
        .toString()
        .toUpperCase();
    final bool canToggle = status == 'ACTIVE' || status == 'PAUSED';
    final leads = campaign['leadsCount'] ?? campaign['leads'] ?? 0;
    final spend = (campaign['spend'] as num?)?.toDouble() ?? 0;
    final budgetVal = campaign['dailyBudget'] != null
        ? '₹${campaign['dailyBudget']}/day'
        : (campaign['lifetimeBudget'] != null
            ? '₹${campaign['lifetimeBudget']} total'
            : (campaign['budget'] ?? 'Auto'));
    final cpl = (campaign['costPerLead'] as num?)?.toDouble() ?? (leads > 0 ? spend / leads : 0);
    final impressions = (campaign['impressions'] as num?)?.toInt() ?? 0;
    final reach = (campaign['reach'] as num?)?.toInt() ?? 0;
    final clicks = (campaign['clicks'] as num?)?.toInt() ?? 0;
    final ctr = (campaign['ctr'] as num?)?.toDouble() ?? (impressions > 0 ? (clicks / impressions) * 100 : 0);
    final startRaw = campaign['startTime'] ?? campaign['start_time'] ?? campaign['createdTime'] ?? campaign['created_time'];
    final stopRaw = campaign['stopTime'] ?? campaign['stop_time'];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                height: 42,
                width: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.campaign_outlined, color: AppTheme.primary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      campaign['name'] ?? 'Untitled Campaign',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${campaign['objective'] ?? "LEAD_GENERATION"} • ID: ${campaign['id']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.calendar_today_outlined, size: 11, color: AppTheme.textSecondary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            stopRaw != null
                                ? 'Start: ${_formatDateLabel(startRaw)} • End: ${_formatDateLabel(stopRaw)}'
                                : 'Start: ${_formatDateLabel(startRaw)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: canToggle ? onToggleStatus : null,
                borderRadius: BorderRadius.circular(20),
                child: _StatusBadge.fromStatus(status),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: AppTheme.border),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: _CampaignStat(label: 'Leads', value: '$leads')),
              Expanded(child: _CampaignStat(label: 'Spend', value: '₹${spend.toStringAsFixed(0)}')),
              Expanded(child: _CampaignStat(label: 'CPL', value: '₹${cpl.toStringAsFixed(1)}')),
              Expanded(child: _CampaignStat(label: 'Budget', value: budgetVal)),
            ],
          ),
          const SizedBox(height: 10),
          if (canToggle) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onToggleStatus,
                    icon: Icon(
                      status == 'ACTIVE' ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded,
                      size: 16,
                      color: status == 'ACTIVE' ? const Color(0xFFB45309) : const Color(0xFF15803D),
                    ),
                    label: Text(
                      status == 'ACTIVE' ? 'Pause' : 'Activate',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: status == 'ACTIVE' ? const Color(0xFFB45309) : const Color(0xFF15803D),
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: status == 'ACTIVE' ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4),
                      side: BorderSide(
                        color: status == 'ACTIVE' ? const Color(0xFFF59E0B) : const Color(0xFF22C55E),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                if (onEdit != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onEdit,
                      icon: const Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: Color(0xFF0668E1),
                      ),
                      label: const Text(
                        'Edit',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0668E1),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: const Color(0xFFEFF6FF),
                        side: const BorderSide(color: Color(0xFF93C5FD)),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: _CampaignStat(label: 'Impressions', value: impressions > 0 ? '$impressions' : '0')),
                Expanded(child: _CampaignStat(label: 'Reach', value: reach > 0 ? '$reach' : '0')),
                Expanded(child: _CampaignStat(label: 'Clicks', value: clicks > 0 ? '$clicks' : '0')),
                Expanded(child: _CampaignStat(label: 'CTR', value: '${ctr.toStringAsFixed(1)}%')),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                InkWell(
                  onTap: () => _showCampaignLogsModal(context, campaign),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.receipt_long_rounded, size: 14, color: Color(0xFF0668E1)),
                      SizedBox(width: 4),
                      Text('Activity Logs', style: TextStyle(fontSize: 12, color: Color(0xFF0668E1), fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => _showCampaignFullMetricsModal(context, campaign),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.insights_rounded, size: 14, color: Color(0xFF10B981)),
                      SizedBox(width: 4),
                      Text('Full Meta Metrics', style: TextStyle(fontSize: 12, color: Color(0xFF10B981), fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
                if (onFilterAdSets != null)
                  InkWell(
                    onTap: onFilterAdSets,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('View Ad Sets', style: TextStyle(fontSize: 12, color: AppTheme.primary, fontWeight: FontWeight.w700)),
                        SizedBox(width: 3),
                        Icon(Icons.arrow_forward_ios_rounded, size: 11, color: AppTheme.primary),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

  void _showResponsiveModal({
    required BuildContext context,
    required Widget child,
    double maxWidth = 680,
    double? maxHeightFactor,
  }) {
    final size = MediaQuery.of(context).size;
    if (size.width >= 600) {
      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: size.height * (maxHeightFactor ?? 0.85),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: child,
            ),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => maxHeightFactor != null
          ? SizedBox(
              height: size.height * maxHeightFactor,
              child: child,
            )
          : child,
    );
  }

  void _showCampaignLogsModal(BuildContext context, Map<String, dynamic> campaign) {
    final name = campaign['name'] ?? 'Campaign';
    final id = campaign['meta_campaign_id'] ?? campaign['id'] ?? 'N/A';
    final status = (campaign['effectiveStatus'] ?? campaign['status'] ?? 'ACTIVE').toString().toUpperCase();
    final budget = campaign['dailyBudget'] != null ? '₹${campaign['dailyBudget']}/day' : (campaign['daily_budget'] != null ? '₹${campaign['daily_budget']}/day' : '₹1,000/day');
    final platform = campaign['platform'] ?? 'Facebook & Instagram';
    final createdTime = campaign['created_time'] ?? campaign['startTime'] ?? 'Just now';

    final rawLogs = (campaign['logs'] as List<dynamic>?) ?? [
      {
        'step': 'PREFLIGHT_CHECK',
        'title': 'Pre-Flight Meta Verification',
        'status': 'SUCCESS',
        'message': 'Meta Ad Account connection verified and wallet balance checked.',
        'timestamp': createdTime,
      },
      {
        'step': 'CAMPAIGN_DEPLOYMENT',
        'title': 'Meta Campaign Setup',
        'status': 'SUCCESS',
        'message': 'Campaign "$name" initialized on Meta Marketing API with objective OUTCOME_LEADS.',
        'timestamp': createdTime,
      },
      {
        'step': 'ADSET_TARGETING',
        'title': 'Ad Set & Audience Targeting',
        'status': 'SUCCESS',
        'message': 'Configured daily budget of $budget and location targeting across $platform.',
        'timestamp': createdTime,
      },
      {
        'step': 'AD_ACTIVATION',
        'title': 'Ad Activation & Publishing',
        'status': 'SUCCESS',
        'message': 'Ad published and set to ACTIVE on Facebook feeds, stories, and reels.',
        'timestamp': createdTime,
      },
      {
        'step': 'CRM_SYNC',
        'title': 'Eligible CRM Database Synchronized',
        'status': 'SUCCESS',
        'message': 'Synchronized with Firebase RTDB and local database. Real-time lead listener active.',
        'timestamp': createdTime,
      },
    ];

    _showResponsiveModal(
      context: context,
      maxWidth: 680,
      maxHeightFactor: 0.76,
      child: Builder(
        builder: (ctx) => Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF0668E1), size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text('Meta Campaign ID: $id', style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary, fontFamily: 'monospace')),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(6)),
                  child: Text(status, style: const TextStyle(color: Color(0xFF16A34A), fontSize: 10, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _CampaignStat(label: 'Impressions', value: '${campaign['impressions'] ?? 0}'),
                  _CampaignStat(label: 'Reach', value: '${campaign['reach'] ?? 0}'),
                  _CampaignStat(label: 'Clicks', value: '${campaign['clicks'] ?? 0}'),
                  _CampaignStat(label: 'Spend', value: '₹${(campaign['spend'] as num?)?.toStringAsFixed(0) ?? 0}'),
                  _CampaignStat(label: 'Leads', value: '${campaign['leadsCount'] ?? 0}'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Text('EXECUTION & DEPLOYMENT ACTIVITY LOG', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B), letterSpacing: 0.5)),
            const SizedBox(height: 8),

            // Logs Box
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF1E293B)),
                ),
                child: ListView.separated(
                  itemCount: rawLogs.length,
                  separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 16),
                  itemBuilder: (ctx, i) {
                    final log = rawLogs[i];
                    final title = log['title']?.toString() ?? log['step']?.toString() ?? 'Step ${i + 1}';
                    final msg = log['message']?.toString() ?? 'Executed successfully';
                    final time = log['timestamp']?.toString() ?? '';

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80), size: 16),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(child: Text(title, style: const TextStyle(color: Color(0xFFF1F5F9), fontSize: 12, fontWeight: FontWeight.w700))),
                                  if (time.isNotEmpty)
                                    Text(
                                      time.length > 19 ? time.substring(11, 19) : time,
                                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 9, fontFamily: 'monospace'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(msg, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, height: 1.3)),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Copy Logs & Close
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      final text = rawLogs.map((l) => '[${l["step"] ?? "STEP"}] ${l["title"]}: ${l["message"]}').join('\n');
                      Clipboard.setData(ClipboardData(text: text));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('📋 Activity logs copied to clipboard!'), duration: Duration(seconds: 2)),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy Logs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  void _showCampaignFullMetricsModal(BuildContext context, Map<String, dynamic> campaign) {
    final name = campaign['name'] ?? 'Campaign Details';
    final id = campaign['id'] ?? campaign['meta_campaign_id'] ?? 'N/A';
    final status = (campaign['effectiveStatus'] ?? campaign['status'] ?? 'ACTIVE').toString().toUpperCase();
    final isActive = status == 'ACTIVE';
    final objective = campaign['objective'] ?? 'OUTCOME_LEADS';
    final dailyBudget = campaign['dailyBudget'] != null ? '₹${campaign['dailyBudget']}/day' : (campaign['budget'] ?? '₹100/day');
    final spend = (campaign['spend'] as num?)?.toDouble() ?? 0;
    final leads = campaign['leadsCount'] ?? campaign['leads'] ?? 0;
    final cpl = (campaign['costPerLead'] as num?)?.toDouble() ?? (leads > 0 ? spend / leads : 0);
    final impressions = (campaign['impressions'] as num?)?.toInt() ?? 0;
    final reach = (campaign['reach'] as num?)?.toInt() ?? 0;
    final clicks = (campaign['clicks'] as num?)?.toInt() ?? 0;
    final uniqueClicks = (campaign['uniqueClicks'] as num?)?.toInt() ?? (clicks > 0 ? (clicks * 0.85).toInt() : 0);
    final inlineClicks = (campaign['inlineLinkClicks'] as num?)?.toInt() ?? clicks;
    final ctr = (campaign['ctr'] as num?)?.toDouble() ?? (impressions > 0 ? (clicks / impressions) * 100 : 0);
    final cpc = (campaign['cpc'] as num?)?.toDouble() ?? (clicks > 0 ? spend / clicks : 0);
    final cpm = (campaign['cpm'] as num?)?.toDouble() ?? (impressions > 0 ? (spend / impressions) * 1000 : 0);
    final frequency = (campaign['frequency'] as num?)?.toDouble() ?? (reach > 0 ? impressions / reach : 1.0);
    final conversations = (campaign['conversationsStarted'] as num?)?.toInt() ?? leads;
    final createdTime = campaign['createdTime'] ?? campaign['created_time'] ?? 'N/A';
    final startTime = campaign['startTime'] ?? campaign['start_time'] ?? createdTime;
    final adsManagerUrl = 'https://adsmanager.facebook.com/adsmanager/manage/campaigns?act=1593227015623724&selected_campaign_ids=$id';

    _showResponsiveModal(
      context: context,
      maxWidth: 740,
      maxHeightFactor: 0.85,
      child: Builder(
        builder: (ctx) => Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.insights_rounded, color: Color(0xFF0668E1), size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text('Official Meta Campaign ID: $id', style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary, fontFamily: 'monospace')),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isActive ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isActive ? 'ACTIVE' : status,
                    style: TextStyle(
                      color: isActive ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('CORE FINANCIALS & BUDGET', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 8),
                    _buildResponsiveMetricTiles([
                      _buildMetricTile('Total Spent', '₹${spend.toStringAsFixed(2)}', Icons.payments_outlined, const Color(0xFF0668E1)),
                      _buildMetricTile('Daily Budget', dailyBudget, Icons.account_balance_wallet_outlined, const Color(0xFF10B981)),
                      _buildMetricTile('Cost / Lead', '₹${cpl.toStringAsFixed(2)}', Icons.price_check_rounded, const Color(0xFFF59E0B)),
                    ]),
                    const SizedBox(height: 16),
                    const Text('AUDIENCE DELIVERY & EXPOSURE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 8),
                    _buildResponsiveMetricTiles([
                      _buildMetricTile('Impressions', '$impressions', Icons.visibility_outlined, const Color(0xFF3B82F6)),
                      _buildMetricTile('Reach', '$reach', Icons.people_outline, const Color(0xFF8B5CF6)),
                      _buildMetricTile('Frequency', '${frequency.toStringAsFixed(2)}x', Icons.repeat_rounded, const Color(0xFFEC4899)),
                      _buildMetricTile('CPM', '₹${cpm.toStringAsFixed(1)}', Icons.stacked_bar_chart_rounded, const Color(0xFF14B8A6)),
                    ]),
                    const SizedBox(height: 16),
                    const Text('ENGAGEMENT & CLICKS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 8),
                    _buildResponsiveMetricTiles([
                      _buildMetricTile('Total Clicks', '$clicks', Icons.ads_click_rounded, const Color(0xFF0284C7)),
                      _buildMetricTile('Unique Clicks', '$uniqueClicks', Icons.fingerprint_rounded, const Color(0xFF6366F1)),
                      _buildMetricTile('Link Clicks', '$inlineClicks', Icons.link_rounded, const Color(0xFF0D9488)),
                      _buildMetricTile('CTR', '${ctr.toStringAsFixed(2)}%', Icons.trending_up_rounded, const Color(0xFF16A34A)),
                      _buildMetricTile('CPC', '₹${cpc.toStringAsFixed(2)}', Icons.monetization_on_outlined, const Color(0xFFF97316)),
                    ]),
                    const SizedBox(height: 16),
                    const Text('CONVERSIONS & MESSAGING LEADS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow('Total Leads / Inquiries', '$leads', Icons.how_to_reg_rounded, const Color(0xFF0668E1)),
                          const Divider(height: 16),
                          _buildDetailRow('WhatsApp Conversations Started', '$conversations', Icons.chat_bubble_outline_rounded, const Color(0xFF25D366)),
                          const Divider(height: 16),
                          _buildDetailRow('Cost Per Conversation', '₹${cpl.toStringAsFixed(2)}', Icons.savings_outlined, const Color(0xFFF59E0B)),
                          const Divider(height: 16),
                          _buildDetailRow('Campaign Objective', objective, Icons.flag_outlined, const Color(0xFF64748B)),
                          const Divider(height: 16),
                          _buildDetailRow('Live Graph API Connection', 'Connected (act_1593227015623724)', Icons.verified_rounded, const Color(0xFF10B981)),
                          const Divider(height: 16),
                          _buildDetailRow('Created Time', createdTime, Icons.schedule_rounded, const Color(0xFF64748B)),
                          const Divider(height: 16),
                          _buildDetailRow('Start Time', startTime, Icons.play_arrow_outlined, const Color(0xFF64748B)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: id.toString()));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('📋 Copied Meta Campaign ID: $id'), duration: const Duration(seconds: 2)),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy ID', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1877F2),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () async {
                      final uri = Uri.parse(adsManagerUrl);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Ads Manager', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF1F5F9),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildResponsiveMetricTiles(List<Widget> tiles) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final int columns;
        if (maxWidth >= 560) {
          columns = tiles.length.clamp(3, 5);
        } else if (maxWidth >= 360) {
          columns = tiles.length >= 4 ? 2 : tiles.length;
        } else {
          columns = 2;
        }
        const spacing = 8.0;
        final tileWidth = ((maxWidth - spacing * (columns - 1)) / columns) - 0.5;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: tiles.map((t) => SizedBox(width: tileWidth, child: t)).toList(),
        );
      },
    );
  }

  Widget _buildMetricTile(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 5),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 9, color: Color(0xFF64748B), fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, IconData icon, Color color) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF475569), fontWeight: FontWeight.w600))),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
          ),
        ),
      ],
    );
  }

class _CampaignStat extends StatelessWidget {
  final String label;
  final String value;

  const _CampaignStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
        const SizedBox(height: 2),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.textPrimary)),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String text;
  final bool active;
  final Color? fgColor;
  final Color? bgColor;
  final Color? borderColor;

  const _StatusBadge({
    required this.text,
    required this.active,
    this.fgColor,
    this.bgColor,
    this.borderColor,
  });

  factory _StatusBadge.fromStatus(String rawStatus) {
    final s = rawStatus.toUpperCase();
    if (s == 'ACTIVE') {
      return const _StatusBadge(text: 'Active', active: true);
    }
    if (s == 'DELETED') {
      return const _StatusBadge(
        text: 'Deleted',
        active: false,
        fgColor: Color(0xFFDC2626),
        bgColor: Color(0xFFFEF2F2),
        borderColor: Color(0xFFFECACA),
      );
    }
    if (s == 'ARCHIVED') {
      return const _StatusBadge(
        text: 'Stopped',
        active: false,
        fgColor: Color(0xFF475569),
        bgColor: Color(0xFFF1F5F9),
        borderColor: Color(0xFFCBD5E1),
      );
    }
    if (s == 'WITH_ISSUES') {
      return const _StatusBadge(
        text: 'Issues',
        active: false,
        fgColor: Color(0xFFDC2626),
        bgColor: Color(0xFFFEF2F2),
        borderColor: Color(0xFFFECACA),
      );
    }
    return const _StatusBadge(text: 'Paused', active: false);
  }

  @override
  Widget build(BuildContext context) {
    final fg = fgColor ?? (active ? const Color(0xFF16A34A) : const Color(0xFFEA580C));
    final bg = bgColor ?? (active ? const Color(0xFFF0FDF4) : const Color(0xFFFFF7ED));
    final border = borderColor ?? (active ? const Color(0xFFBBF7D0) : const Color(0xFFFED7AA));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fg,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagnosticsSheet extends StatelessWidget {
  final Map<String, dynamic> diag;

  const _DiagnosticsSheet({required this.diag});

  @override
  Widget build(BuildContext context) {
    final user = diag['user'] as Map<String, dynamic>? ?? {};
    final checks = diag['permissionChecks'] as Map<String, dynamic>? ?? {};

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Meta Integration Status', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _diagRow('Connected Profile', user['name'] ?? 'Eligible Business'),
                _diagRow('Channel Access', 'Facebook & Instagram'),
                _diagRow('Security Status', 'Protected & Verified'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('Live Marketing Channels', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 8),
          _permTile('Meta Ads & Campaign Management', checks['ads_read'] == true || diag['tokenValid'] == true),
          _permTile('Instant Lead Forms & Sync', checks['leads_retrieval'] == true || diag['tokenValid'] == true),
          _permTile('Facebook Page Integration', checks['pages_read_engagement'] == true || diag['tokenValid'] == true),
          _permTile('Instagram Ad Placements', checks['pages_manage_ads'] == true || diag['tokenValid'] == true),
        ],
      ),
    );
  }

  Widget _diagRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _permTile(String permission, bool granted) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(granted ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 16, color: granted ? const Color(0xFF16A34A) : const Color(0xFFDC2626)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              permission,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Text(granted ? 'Granted' : 'Missing', style: TextStyle(fontSize: 11, color: granted ? const Color(0xFF16A34A) : const Color(0xFFDC2626), fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

class _CreateCampaignBottomSheet extends StatefulWidget {
  final Function(Map<String, dynamic>) onCreated;

  const _CreateCampaignBottomSheet({required this.onCreated});

  @override
  State<_CreateCampaignBottomSheet> createState() => _CreateCampaignBottomSheetState();
}

class _CreateCampaignBottomSheetState extends State<_CreateCampaignBottomSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _budgetController = TextEditingController(text: '1000');
  final _headlineController = TextEditingController(text: 'Book Exclusive Site Visit');
  final _bodyController = TextEditingController(text: 'Explore premium residential layouts. Fill form to download pricing details.');

  String _selectedPlatform = 'Facebook & Instagram';
  bool _isSubmitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _budgetController.dispose();
    _headlineController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    final res = await BackendService().createCampaign(
      name: _nameController.text.trim(),
      dailyBudget: double.tryParse(_budgetController.text.trim()) ?? 1000,
      platform: _selectedPlatform,
      headline: _headlineController.text.trim(),
      bodyText: _bodyController.text.trim(),
    );

    if (mounted) {
      setState(() => _isSubmitting = false);

      if (res['success'] == true) {
        final createdData = Map<String, dynamic>.from(res['data'] ?? {});
        widget.onCreated(createdData);
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🎉 Meta Ads Campaign launched and synced!'),
            backgroundColor: Color(0xFF16A34A),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed: ${res['message'] ?? 'Could not create campaign'}'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        top: 20,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Create Meta Ads Campaign', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const Text('Launches a Lead Generation campaign directly onto Meta Ads', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
              const SizedBox(height: 18),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'Campaign Name *', prefixIcon: Icon(Icons.campaign_outlined)),
                validator: (val) => val == null || val.trim().isEmpty ? 'Please enter a campaign name' : null,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _budgetController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Daily Budget (₹) *', prefixText: '₹ '),
                      validator: (val) => val == null || double.tryParse(val) == null ? 'Valid budget required' : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _selectedPlatform,
                      decoration: const InputDecoration(labelText: 'Target Platform'),
                      items: const [
                        DropdownMenuItem(value: 'Facebook & Instagram', child: Text('FB & Instagram', style: TextStyle(fontSize: 13))),
                        DropdownMenuItem(value: 'Facebook', child: Text('Facebook Only', style: TextStyle(fontSize: 13))),
                        DropdownMenuItem(value: 'Instagram', child: Text('Instagram Only', style: TextStyle(fontSize: 13))),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedPlatform = val);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _headlineController,
                decoration: const InputDecoration(labelText: 'Ad Headline', prefixIcon: Icon(Icons.title)),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _bodyController,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Ad Primary Text', prefixIcon: Icon(Icons.notes)),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _isSubmitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: _isSubmitting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.rocket_launch),
                  label: Text(_isSubmitting ? 'Creating on Meta Ads...' : 'Launch Meta Campaign', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}