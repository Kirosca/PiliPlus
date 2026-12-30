import 'package:material_ui/material_ui.dart';

/// 轻量路由栈记录器：支持在保留顶层退场动画的同时静默移除所有中间路由，
/// 避免 `popUntil` 逐层 pop 时短暂露出中间页（如从规则页直达首页选推 Tab 时闪过频道管理页）。
class BiliRouteHistoryObserver extends NavigatorObserver {
  static final BiliRouteHistoryObserver instance = BiliRouteHistoryObserver._();

  BiliRouteHistoryObserver._();

  final List<Route<dynamic>> _stack = <Route<dynamic>>[];
  final Set<VoidCallback> _rootReturnListeners = <VoidCallback>{};

  /// 当前导航栈中是否存在覆盖在首页根路由之上的其他 [PageRoute]
  bool get isCoveredByPageRoute =>
      _stack.any((r) => r is PageRoute<dynamic> && !r.isFirst);

  /// 注册「退回首页根路由（无上层 PageRoute 覆盖）」回调
  void addRootReturnListener(VoidCallback listener) {
    _rootReturnListeners.add(listener);
  }

  /// 注销「退回首页根路由」回调
  void removeRootReturnListener(VoidCallback listener) {
    _rootReturnListeners.remove(listener);
  }

  void _notifyRootReturnIfNeeded() {
    if (isCoveredByPageRoute || _rootReturnListeners.isEmpty) return;
    final snapshot = List<VoidCallback>.from(_rootReturnListeners);
    for (final listener in snapshot) {
      try {
        listener();
      } catch (_) {}
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    if (route is PageRoute<dynamic>) {
      _notifyRootReturnIfNeeded();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    if (route is PageRoute<dynamic>) {
      _notifyRootReturnIfNeeded();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final idx = oldRoute != null ? _stack.indexOf(oldRoute) : -1;
    if (idx >= 0) {
      if (newRoute != null) {
        _stack[idx] = newRoute;
      } else {
        _stack.removeAt(idx);
      }
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
    if (oldRoute is PageRoute<dynamic> || newRoute is PageRoute<dynamic>) {
      _notifyRootReturnIfNeeded();
    }
  }

  /// 清理测试间残留路由栈状态（保留已注册的存活控制器监听器）
  void clearForTest() => _stack.clear();

  /// 静默移除当前顶层页与首页根路由之间的全部中间页，再仅对顶层页执行一次 pop。
  /// 顶层页退场动画拉开的第 0 帧即为首页，彻底消除中间页闪现。
  void popDirectlyToFirst(BuildContext context) {
    final navigator = Navigator.of(context);
    final currentRoute = ModalRoute.of(context);
    if (currentRoute == null || currentRoute.isFirst) return;

    final currentIdx = _stack.lastIndexOf(currentRoute);
    if (currentIdx > 0) {
      final hasRootInStack = _stack
          .take(currentIdx)
          .any((r) => r.navigator == navigator && r.isFirst);
      final middleRoutes = _stack.sublist(0, currentIdx).reversed.toList();
      for (final route in middleRoutes) {
        if (route.navigator == navigator &&
            !route.isFirst &&
            !route.isCurrent) {
          navigator.removeRoute(route);
        }
      }
      if (hasRootInStack) {
        navigator.pop();
        return;
      }
    }

    navigator.popUntil((route) => route.isFirst);
  }
}
