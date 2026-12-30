import 'package:get_it/get_it.dart';
import '../network/dio_client.dart';
import '../security/app_crypto_service.dart';
import '../security/encrypted_storage_service.dart';
import '../../features/auth/data/repositories/auth_repository.dart';
import '../../features/dashboard/data/repositories/dashboard_repository.dart';
import '../../features/devices/data/repositories/device_repository.dart';
import '../../features/users/data/repositories/user_repository.dart';
import '../../features/deployment/data/repositories/deployment_repository.dart';
import '../../features/device_groups/data/repositories/device_group_repository.dart';
import '../../features/audit/data/repositories/audit_repository.dart';
import '../../features/sessions/data/repositories/session_repository.dart';
import '../../features/support/data/repositories/support_ticket_repository.dart';
import '../../features/support/presentation/support_ticket_manager.dart';

import '../../features/auth/presentation/bloc/auth_bloc.dart';
import '../../features/remote/data/services/floating_session_manager.dart';

final getIt = GetIt.instance;

void configureDependencies({String baseUrl = ''}) {
  // Core Security & Storage
  getIt.registerLazySingleton<AppCryptoService>(() => AppCryptoService());
  getIt.registerLazySingleton<EncryptedStorageService>(
      () => EncryptedStorageService(crypto: getIt<AppCryptoService>()));

  // Core Network
  final dioClient = DioClient(baseUrl: baseUrl);
  getIt.registerSingleton<DioClient>(dioClient);

  // Feature Repositories
  getIt.registerLazySingleton<AuthRepository>(
      () => AuthRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<DashboardRepository>(
      () => DashboardRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<DeviceRepository>(
      () => DeviceRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<UserRepository>(
      () => UserRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<DeploymentRepository>(
      () => DeploymentRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<DeviceGroupRepository>(
      () => DeviceGroupRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<AuditRepository>(
      () => AuditRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<SessionRepository>(
      () => SessionRepository(getIt<DioClient>()));
  getIt.registerLazySingleton<SupportTicketRepository>(
      () => SupportTicketRepository(getIt<DioClient>()));

  // Feature Managers & BLoCs
  getIt.registerLazySingleton<FloatingSessionManager>(
      () => FloatingSessionManager());
  getIt.registerLazySingleton<SupportTicketManager>(
      () => SupportTicketManager(getIt<SupportTicketRepository>()));
  getIt
      .registerLazySingleton<AuthBloc>(() => AuthBloc(getIt<AuthRepository>()));
}
