/// A task keeps its engine and provider until its final cleanup. Multiple
/// employees may use the same service, but route changes need exclusive access.
class ModelServiceBusy implements Exception {
  const ModelServiceBusy(this.message);
  final String message;
  @override
  String toString() => message;
}

class ModelServiceUsage {
  static final _users = <String, int>{};
  static final _changes = <String>{};

  static void Function() use(String resource) {
    if (_changes.contains(resource)) {
      throw const ModelServiceBusy('正在更改模型服务，请稍后再试');
    }
    _users.update(resource, (count) => count + 1, ifAbsent: () => 1);
    return () {
      final count = _users[resource]! - 1;
      if (count == 0) {
        _users.remove(resource);
      } else {
        _users[resource] = count;
      }
    };
  }

  static Future<T> change<T>(
    String resource,
    Future<T> Function() action,
  ) async {
    if (_users.containsKey(resource)) {
      throw const ModelServiceBusy('有任务正在使用该服务，请在任务完成或停止后再修改');
    }
    if (!_changes.add(resource)) {
      throw const ModelServiceBusy('正在保存模型服务，请稍后再试');
    }
    try {
      return await action();
    } finally {
      _changes.remove(resource);
    }
  }
}
