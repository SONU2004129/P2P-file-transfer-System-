import 'package:flutter/material.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 5, // Placeholder count
      itemBuilder: (context, index) {
        final bool isSend = index % 2 == 0;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: isSend 
                  ? Colors.blue.withOpacity(0.2) 
                  : Colors.green.withOpacity(0.2),
              child: Icon(
                isSend ? Icons.arrow_upward : Icons.arrow_downward,
                color: isSend ? Colors.blue : Colors.green,
              ),
            ),
            title: Text('file_transfer_${index + 1}.zip'),
            subtitle: Text(isSend ? 'Sent to Desktop' : 'Received from Laptop'),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Text('45 MB', style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  'Today',
                  style: TextStyle(color: Colors.grey[500], fontSize: 12),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
