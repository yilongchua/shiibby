# animal word, clip words, limbs clause, food (picture words), drinking verb
P={
'shibby':('dog','orange and white cartoon Shiba Inu dog','Exactly four legs and one curled tail.','a round red food bowl heaped with brown bone-shaped dog biscuits','laps'),
'bernese':('dog','black, white and brown cartoon Bernese Mountain Dog','Exactly four legs and one bushy tail.','a round red food bowl holding one big juicy meat bone','laps'),
'border-collie':('dog','black, white and brown cartoon Border Collie dog','Exactly four legs and one fluffy tail with a white tip.','a round red food bowl heaped with brown round dog kibble','laps'),
'carrot':('rabbit','cocoa brown floppy-eared cartoon rabbit','Exactly two front paws, two back feet, two hanging ears and one round tail.','one big bright orange carrot with leafy green top','laps'),
'bunny':('rabbit','warm grey cartoon rabbit with one bent ear','Exactly two arms, two feet, one upright ear, one bent ear and one round tail.','one big bright orange carrot with leafy green top','laps'),
'capybara':('capybara','round caramel brown cartoon baby capybara with rosy cheeks','Exactly four short legs and no tail.','one big slice of red watermelon with green rind','sips'),
'penguin-3':('penguin chick','round slate blue and white cartoon penguin chick','Exactly two smooth flippers and two orange feet.','one silver blue fish','sips'),
'seal':('baby seal','plump silver grey cartoon baby seal','Exactly two front flippers and one tail flipper at the back.','one silver blue fish','sips'),
}
DOG=('shibby','bernese','border-collie')
KEEP=" Keep the head, face, body shape, size, markings and every colour of the {a} exactly as in the picture. {limbs} Same cartoon style, shading and dark outline. Facing right. Everything is fully visible with empty space around it. Plain flat solid orchid pink background, no shadow on the ground, no floor, no text."
NEG="different animal, different face, changed colours, larger animal, long body, human hand, person, fingers, extra legs, extra arms, extra ears, missing legs, two tails, second animal, facing left, ground shadow, floor, grass, room, gradient background, motion lines, text, cropped, blurry, photorealistic, scary, angry"
SPIN='The playful capybara spins round and round on the spot in quick little circles, several full turns in an even rhythm, looking back over its shoulder with a happy open mouth. It has no tail at all: its bottom is smooth, round, plain and evenly brown from every side. All feet stay crisp and clearly drawn.'
def pose(k,s):
    a,w,l,food,_=P[k]
    if s=='eat':
        if k in DOG: t=f'The {a} stands and lowers its head to eat from {food}, which stands on the ground right in front of its front paws. Its muzzle touches the food. Happy half-closed eyes.'
        elif k=='capybara': t=f'The {a} is eating {food}, which stands on the ground right in front of it. Its mouth touches the red part and one bite is missing. Happy eyes.'
        elif k=='penguin-3': t=f'The {a} is holding {food} crosswise in its orange beak, with the fish clearly visible. Happy eyes.'
        elif k=='seal': t=f'The {a} is holding {food} crosswise in its mouth, with the fish clearly visible. Happy eyes.'
        else: t=f'The {a} sits and holds {food} in both front paws up to its mouth and nibbles the tip. Puffed happy cheeks.'
    if s=='drink': t=f'The {a} bends down and lowers its head to drink from a round white ceramic water bowl filled with clear light blue water, which stands on the ground right in front of it. Its mouth touches the water. Relaxed happy eyes.'
    if s=='sleep': t=f'The {a} is lying down on its belly fast asleep, head resting low on the ground, both eyes peacefully closed, small smile. A soft cosy yellow blanket with white polka dots covers its whole back and body, and its tail is hidden under the blanket. Only its head sticks out of the blanket, on the right side of the picture. There is only one {a}.'
    if s=='swing': t=f'The {a} sits happily on a small swing, facing right: a flat brown wooden seat under its bottom hangs from two short straight ropes, one on each side of the body, going straight up to one horizontal brown wooden bar just above its head. The whole bar is visible with empty space above it. Big happy open smile. The feet hang in the air. Nothing else is there.'
    if s=='tail':
        b='tail' if k in DOG or k in('carrot','bunny') else 'bottom'
        t=f'The playful {a} bends its body round in a tight curve and turns its head back over its shoulder to look at its own {b} and tries to catch it, standing on the ground. Excited wide eyes and open happy mouth.'
    if s=='swing' and k in DOG+('capybara',): t+=' It sits like a dog on its folded back legs with straight front legs, not like a human.'
    if k=='bunny': t+=' One ear stands straight up and the tip of the other ear is folded over, exactly as in the picture.'
    return (t+KEEP).format(a=a,limbs=l)
