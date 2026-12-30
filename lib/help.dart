import 'package:flutter/material.dart';

const helpTopics=<String,String>{
 'Musician: join an ensemble':'Sign in from the landing page, then choose Join ensemble and enter the ensemble code, confirm your name and choose an instrument. Older individual invitations still work. Your selected ensemble is shown at the top; expand Switch ensemble to change groups. Refresh music while connected to the internet. Open My Music to practice.',
 'Musician: follow a performance':'While Scotty is open on Performance, a live performance banner appears for a joined ensemble when the director starts. Tap Join performance, or choose the ensemble and tap Follow live performance. The director calls each piece. In individual-part mode, tap the left or right edge to turn your own page. In synchronized score mode, your director turns the pages. If your internet connection drops, Scotty retains the current music and retries automatically.',
 'Reading music':'Tap the left or right edge to go back or forward one page. Pinch to zoom. Zoom saves automatically for each part and orientation. Tap the center for Fit page, performance controls and exit. The layout adapts to portrait and landscape. In a library, use the list or grid button to switch between names and PDF thumbnails.',
 'Director: prepare music and players':'Tap Director, create or select an ensemble, optionally upload a PNG or JPEG logo, then use Library to upload PDFs. Under Players, open Ensemble code, review instruments, save and share the code. Close enrollment when finished. The web director portal supports bulk import and CSV rosters. Only upload authorized music.',
 'Director: performance and setlists':'Start a named performance. Create or edit a named saved setlist, select individual or synchronized mode for each tune, and load the order. Queue a spontaneous piece at the front without removing the rest. Edit the upcoming queue to reorder or skip pieces. Launch next within the conductor screen.',
 'Director: synchronized full score':'Upload exactly one common PDF as instrument All for the piece. Enable Synchronized score and launch the piece. Tap the edges of the current score. Following players see the same page. Network delivery speed depends on the connection.',
 'Director: ensemble-owned devices':'Open Players, Ensemble devices. Generate a one-time code for a fixed part or loaner with authorized part labels. On a signed-out tablet, expand Pair ensemble device on the landing screen and enter the code. The device remains paired across ordinary restarts. Revoke a lost device under Ensemble devices. Pairing requires anonymous authentication enabled by the Scotty project owner.',
 'Administrator: approved accounts':'Open Administration in the director portal. Administrators may approve or revoke directors with verified accounts. Only the protected owner can appoint or remove administrators. Approval does not give access to other ensembles.',
 'Connection status':'The director sees recently reporting online followers, not a count of every offline device. The player display indicates connection recovery and retains the last score. No background push notifications are sent.',
 'Offline performances':'Prepare director music online first, then refresh each player’s downloads. Packs last seven days. Open Hybrid performance on the director device and Follow on players. Allow local network and Bluetooth access. Keep the app open. Tap the colored status for connection details. Use a Wi-Fi session code if discovery fails. Without internet, use Offline performances to host or join. Test with your devices before rehearsal.',
};
class HelpScreen extends StatefulWidget{
 const HelpScreen({super.key});
 @override State<HelpScreen> createState()=>_HelpScreenState();
}
class _HelpScreenState extends State<HelpScreen>{
 String query='';
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Scotty help')),body:ListView(padding:const EdgeInsets.all(16),children:[
 TextField(onChanged:(v)=>setState(()=>query=v.toLowerCase()),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search help')),
 for(final e in helpTopics.entries.where((e)=>('${e.key} ${e.value}').toLowerCase().contains(query)))ExpansionTile(title:Text(e.key),children:[Padding(padding:const EdgeInsets.fromLTRB(16,0,16,16),child:Text(e.value))]),
 ]));
}

