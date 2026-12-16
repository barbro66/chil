CLIP(title='short.mov', setting='''A sighted-guide exercise in a university entrance hall and staircase. PAR puts on a
blindfold and GUI guides him to the stairs and up two flights.''')
P('GUI', 'guide, orange striped top, lapel microphone', {'*': 'body', '•': 'gaze'})
P('PAR', 'man in black T-shirt; takes his glasses off (line 4), puts on a blindfold (line 11)', {'+': 'body'})
P('CAP', 'man in white cap, beside the camera; his talk is transcribed, his conduct is not')
P('psb', 'passer-by', {'§': 'conduct'})
LIMIT('The words come from automatic recognition passes that were compared. Where the passes disagree, the words are in parentheses.')


X('Glasses and counter', 0.0, 19.0)
L(0.0, 0.6, '', '(0.6)')
L(0.6, 3.0, '(PAR)', "this is recording (right now). {2}you don't have to do {3}anything else.",
  T('PAR', '+', 2, 3, 'walks into frame from camera', 1.9, 2.8))
L(3.0, 4.82, '', '{1}(1.8){2}',
  T('PAR', '+', 1, None, 'looks down at blindfold held in both hands', 3.0, 4.5),
  T('GUI', '•', 1, 2, "looks at PAR's hands", 3.0, 4.2))
L(4.82, 5.2, '(PAR)', '{1}(should I {2}get this)?{3}',
  T('PAR', '+', None, 1, '', 4.5, 4.5),
  T('PAR', '+', 1, 3, 'takes glasses off, RH', 4.5, 5.3),
  T('GUI', '•', 1, 3, 'looks up and away', 4.2, 5.2),
  F(2, 4.9, 'PAR takes his glasses off with his right hand', box=(470, 120, 662, 288)))
L(5.2, 8.0, '', '{1}(0.3) ( ) (0.5){2}(1.6){3}',
  T('PAR', '+', 1, 2, 'folds glasses', 5.3, 6.0),
  T('PAR', '+', 2, 3, 'RH at right trouser pocket', 6.0, 7.6),
  T('GUI', '•', 1, None, "looks at PAR's hands", 5.2, 8.4),
  F(2, 6.8, "PAR's hands at his trouser pocket, blindfold hanging", box=(370, 400, 570, 590)))
L(8.0, 10.33, 'GUI', 'you can {1}just (0.5) put it on the {2}counter over {3}there.=',
  T('GUI', '*', 1, 3, 'points LH, arm extended twd reception counter', 8.2, 9.8),
  T('GUI', '•', None, 1, '', 8.4, 8.4),
  T('GUI', '•', 2, None, 'looks twd counter', 9.0, 10.0),
  T('PAR', '+', 2, None, 'turns, walks to counter', 9.0, 12.5),
  F(2, 9.0, 'GUI points to the reception counter with her whole left arm', box=(623, 178, 920, 370)))
L(10.37, 10.8, 'GUI', "=we're {1}coming back.",
  T('GUI', '•', None, 1, '', 10.0, 10.0),
  T('GUI', '•', 1, None, 'follows PAR', 10.0, 13.8))
L(10.8, 13.5, '', '(1.7){2}(1.0)',
  T('PAR', '+', None, 2, '', 12.5, 12.5),
  T('PAR', '+', 2, None, 'at counter, puts object down', 12.5, 14.5),
  F(2, 13.5, 'PAR at the reception counter', box=(400, 240, 540, 460)))
L(13.5, 15.5, '', '(0.5){2}(1.0){3}(0.5)',
  T('GUI', '•', None, 2, '', 13.8, 13.8),
  T('GUI', '*', 2, 3, 'turns to camera, smiles', 14.0, 15.3),
  T('PAR', '+', None, 3, '', 14.5, 14.5),
  T('PAR', '+', 3, None, 'walks back, both hands on blindfold', 14.5, 18.2),
  F(2, 14.6, 'GUI turns to the camera', box=(820, 210, 1000, 400)),
  F(3, 16.5, 'PAR walks back with both hands on the blindfold', box=(370, 180, 510, 370)))
L(15.5, 19.0, '', '{1}(2.7){2}(0.8)',
  T('GUI', '•', 1, None, 'looks at PAR', 16.0, 27.3),
  T('PAR', '+', None, 2, '', 18.2, 18.2),
  T('PAR', '+', 2, None, 'stops, opens blindfold strap', 18.2, 19.2))

