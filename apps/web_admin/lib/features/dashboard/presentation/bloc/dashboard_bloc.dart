import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/models/dashboard_stat.dart';
import '../../data/repositories/dashboard_repository.dart';

abstract class DashboardEvent {}

class DashboardLoadRequested extends DashboardEvent {}

abstract class DashboardState {}

class DashboardInitial extends DashboardState {}

class DashboardLoading extends DashboardState {}

class DashboardLoaded extends DashboardState {
  final DashboardStat stats;
  final LineChartData sessionChart;
  final WolDashboardStat wolStats;
  final List<RecentSessionItem> recentSessions;
  final List<PieChartItem> pieCharts;
  final ServerConnectivity connectivity;

  // Backward compatibility alias
  LineChartData get lineChart => sessionChart;

  DashboardLoaded({
    required this.stats,
    required this.sessionChart,
    required this.wolStats,
    required this.recentSessions,
    required this.pieCharts,
    required this.connectivity,
  });
}

class DashboardError extends DashboardState {
  final String message;
  DashboardError(this.message);
}

class DashboardBloc extends Bloc<DashboardEvent, DashboardState> {
  final DashboardRepository _repository;

  DashboardBloc(this._repository) : super(DashboardInitial()) {
    on<DashboardLoadRequested>(_onLoadRequested);
  }

  Future<void> _onLoadRequested(
      DashboardLoadRequested event, Emitter<DashboardState> emit) async {
    emit(DashboardLoading());
    try {
      final statsFuture =
          _repository.getStats().catchError((_) => const DashboardStat(
                totalDevices: 0,
                onlineDevices: 0,
                totalUsers: 0,
                activeSessions: 0,
                todayAudits: 0,
              ));
      final lineChartFuture =
          _repository.getLineCharts().catchError((_) => const LineChartData(
                xAxis: [],
                sessions: [],
                fileTransfers: [],
              ));
      final wolStatsFuture = _repository.getWolStats().catchError((_) =>
          const WolDashboardStat(
            totalRequests: 0,
            todayRequests: 0,
            successCount: 0,
            failedCount: 0,
            pendingCount: 0,
            successRate: 0.0,
            activeRelays: 0,
            coveredSubnets: 0,
            recentLogs: [],
          ));
      final recentSessionsFuture = _repository
          .getRecentSessions()
          .catchError((_) => <RecentSessionItem>[]);
      final pieChartsFuture =
          _repository.getPieCharts().catchError((_) => <PieChartItem>[]);
      final connectivityFuture = _repository
          .getConnectivity()
          .catchError((_) => const ServerConnectivity(
                idServer: ConnectivityTarget(
                    status: 'unknown', message: '', target: '', durationMs: 0),
                relayServer: ConnectivityTarget(
                    status: 'unknown', message: '', target: '', durationMs: 0),
                apiServer: ConnectivityTarget(
                    status: 'unknown', message: '', target: '', durationMs: 0),
                key: ConnectivityTarget(
                    status: 'unknown', message: '', target: '', durationMs: 0),
              ));

      final results = await Future.wait([
        statsFuture,
        lineChartFuture,
        wolStatsFuture,
        recentSessionsFuture,
        pieChartsFuture,
        connectivityFuture,
      ]);

      emit(DashboardLoaded(
        stats: results[0] as DashboardStat,
        sessionChart: results[1] as LineChartData,
        wolStats: results[2] as WolDashboardStat,
        recentSessions: results[3] as List<RecentSessionItem>,
        pieCharts: results[4] as List<PieChartItem>,
        connectivity: results[5] as ServerConnectivity,
      ));
    } catch (e) {
      emit(DashboardError(e.toString()));
    }
  }
}
