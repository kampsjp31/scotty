import 'package:flutter/material.dart';

const helpTopics=<String,String>{
 'Musician: join an ensemble':'Open Ensembles, sign in using your personal account, then paste the invitation code from your director. Refresh music while connected to the internet. Open My Music to practice.',
 'Musician: follow a performance':'Open Ensembles, choose the ensemble, and tap Follow live performance. The director calls each piece. In individual-part mode, tap the left or right edge to turn your own page. In synchronized score mode, your director turns the pages.',
 'Reading music':'Tap the left or right edge to go back or forward one page. Pinch to zoom. Use full screen to hide the toolbar. The layout adapts to portrait and landscape. In a library, use the list or grid button to switch between names and PDF thumbnails.',
 'Director: prepare music and players':'Open Director portal, create or choose an ensemble, then use Library to upload PDFs. Assign part labels under Players and share each private invitation. The web director portal supports bulk import and CSV rosters. Only upload authorized music.',
 'Director: performance':'Start a named performance. Queue a piece from the repertoire, then launch the next tune. Current score opens the music. The Now Playing and Up Next cards show the current piece and upcoming piece.',
 'Director: synchronized full score':'Upload exactly one common PDF as instrument All for the piece. Enable Synchronized score and launch the piece. Tap the edges of the current score. Following players see the same page. Network delivery speed depends on the connection.',
 'Offline performances':'Refresh and download the whole ensemble pack while online before the event. Offline authorization expires after seven days. Open the hybrid director performance to use the existing local Wi-Fi or supported Android Bluetooth relay. Verify the devices are ready before the performance.',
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
